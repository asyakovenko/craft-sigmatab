import Foundation
import os

public enum ColumnStatistic: String, CaseIterable, Sendable {
    case sum = "SUM", mean = "MEAN", deviation = "STDEV", minimum = "MINIMUM", maximum = "MAXIMUM"
    case range = "RANGE", median = "MEDIAN", squares = "SSQ", total = "COUNT", missing = "NMISS", present = "N"

    public var rowCommand: String { "R" + rawValue }

    static func rowStatistic(_ name: String) -> Self? {
        guard name.first == "R" else { return nil }
        switch name {
        case "RMIN": return .minimum
        case "RMAX": return .maximum
        case "RMISS": return .missing
        default: return Self(rawValue: String(name.dropFirst()))
            ?? Self.allCases.first { $0.rowCommand.prefix(4) == name }
        }
    }

    public var title: String {
        switch self {
        case .sum: "Сумма"
        case .mean: "Среднее"
        case .deviation: "Стандартное отклонение"
        case .minimum: "Минимум"
        case .maximum: "Максимум"
        case .range: "Размах"
        case .median: "Медиана"
        case .squares: "Сумма квадратов"
        case .total: "Всего наблюдений"
        case .missing: "Пропущено"
        case .present: "Непропущенные наблюдения"
        }
    }
}

public enum SessionCommands {
    public struct Record: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public let text: String
        public let worksheet: String
    }

    public struct GraphExport: Sendable {
        public let path: String
        public enum Plot: Sendable {
            case correlations(SeriesCorrelations.Result)
            case dotPlot(AnalysisRun, format: FileFormat, dpi: Double?)
            case timeSeries(TimeSeriesPlot.Result)
            case contours([ContourPlot])
            case scatter3D([ScatterPlot3D])
            case attributeCapability([AttributeCapability.Result], dpi: Double?)
            case nonparametricCapability(NonparametricCapability.Result, format: RasterFormat, dpi: Double?)
            case nonnormalCapability([NonnormalCapability.Result], format: RasterFormat, dpi: Double?)
            case normalCapability([NormalCapability.Result], format: RasterFormat, dpi: Double?)
            case automatedCapability(AutomatedCapability.Result, format: RasterFormat, dpi: Double?)
            case fittedLine(FittedLine.Result, format: RasterFormat, dpi: Double?)
            case fishbone(Fishbone, title: String, format: FileFormat, dpi: Double?)
        }

        public enum FileFormat: Equatable, Sendable {
            case raster(RasterFormat)
            case emf

            init?(command: String) {
                if command == "EMF" { self = .emf }
                else if let raster = RasterFormat(rawValue: command) { self = .raster(raster) }
                else { return nil }
            }

            init?(suffix: String) {
                if suffix == "emf" { self = .emf }
                else if let raster = RasterFormat.allCases.first(where: { $0.matches(suffix) }) { self = .raster(raster) }
                else { return nil }
            }

            public var fileExtension: String {
                switch self {
                case .raster(let format): format.fileExtension
                case .emf: "emf"
                }
            }

            func matches(_ suffix: String) -> Bool {
                switch self {
                case .raster(let format): format.matches(suffix)
                case .emf: suffix == "emf"
                }
            }
        }

        public enum RasterFormat: String, CaseIterable, Sendable {
            case png = "PNGC", grayPNG = "PNGB", jpeg = "JPEG", tiff = "TIF", grayTIFF = "TIFB"
            case bmp = "BMPC", grayBMP = "BMPB", gif = "GIF"

            public var fileExtension: String {
                switch self {
                case .png, .grayPNG: "png"
                case .jpeg: "jpg"
                case .tiff, .grayTIFF: "tif"
                case .bmp, .grayBMP: "bmp"
                case .gif: "gif"
                }
            }

            func matches(_ pathExtension: String) -> Bool {
                pathExtension == fileExtension || (self == .jpeg && pathExtension == "jpeg")
                    || ((self == .tiff || self == .grayTIFF) && pathExtension == "tiff")
            }
        }

        public let plot: Plot

        public var correlations: SeriesCorrelations.Result? {
            if case .correlations(let result) = plot { return result }
            return nil
        }
    }

    public struct Result: Sendable {
        public let workbook: Workbook
        public let worksheet: Worksheet
        public let reports: [AnalysisRun]
        public let history: [Record]
        public let graphExports: [GraphExport]
        public let lastColumnID: String?
        public let issue: String?
        public let updatesFormulaModeOrAllSheets: Bool
    }

    private typealias Command = SessionSyntax.Command
    private typealias Token = SessionSyntax.Token

    private enum Verb: String, CaseIterable {
        case oneT = "ONET", pairT = "PAIR", twoT = "TWOT", separateT = "TWOSAMPLE", oneZ = "ONEZ"
        case oneProportion = "PONE", twoProportions = "PTWO", oneVariance = "ONEV", onePoissonRate = "ONERATE"
        case twoPoissonRates = "TWORATE", twoVariances = "TWOVARIANCES", equalVariances = "VARTEST"
        case outlierTest = "OUTLIER"
        case normality = "NORMTEST", stem = "STEM-AND-LEAF", tally = "TALLY", covariance = "COVARIANCE", correlation = "CORRELATION"
        case crossTabulation = "XTABS"
        case walsh = "WALSH", difference = "WDIFF", slope = "WSLOPE"
        case sign = "STEST", signInterval = "SINTERVAL", wilcoxon = "WTEST", wilcoxonInterval = "WINTERVAL"
        case runs = "RUNS", mannWhitney = "MANN-WHITNEY", kruskalWallis = "KRUSKAL-WALLIS"
        case friedman = "FRIEDMAN", mood = "MOOD"
        case binaryFittedLine = "BFIT", generalizedLinear = "GZLM", prediction = "PREDICT"
        case regression = "REGRESS", generalLinearModel = "GLM", bestSubsets = "BREG"
        case mixedEffects = "REML"
        case meanComparisons = "COMPARE"
        case oneWayANOVA = "ONEWAY"
        case fittedLine = "FITLINE"
        case regressionConstant = "CONSTANT", noRegressionConstant = "NOCONSTANT"
        case clusterObservations = "CLUOBS", clusterVariables = "CLUVARS", kMeans = "KMEANS"
        case discriminant = "DISCRIMINANT", itemAnalysis = "ITEMANALYSIS", correspondence = "CA"
        case multipleCorrespondence = "MCA"
        case lag = "LAG", differences = "DIFFERENCES", multipleLags = "MLAG", movingAverage = "MA"
        case timeSeriesPlot = "TSPLOT", trend = "TREND", singleExponential = "SES", doubleExponential = "DES"
        case areaGraph = "ARGRAPH"
        case empiricalCDF = "ECDF", probabilityPlot = "PPLOT", distributionPlot = "DPLOT", matrixPlot = "MATRIXPLOT", histogram = "HISTOGRAM", intervalPlot = "INTPLOT", heatmap = "HMAP"
        case marginalPlot = "MARGPLOT", scatterPlot = "PLOT", binnedScatterPlot = "NPLOT"
        case bubblePlot = "BUBBLEPLOT"
        case linePlot = "LPLOT"
        case parallelCoordinates = "PARPLOT"
        case variabilityChart = "NMVARCHART", multiVari = "MVARCHART"
        case categoricalGoodness = "TCHISQUARE", storeStats = "STATS"
        case poissonGoodness = "PGOODNESS"
        case graphicalSummary = "GSUMMARY"
        case table = "TABLE"
        case waferPlot = "WAFERPLOT"
        case contourPlot = "CONTOURPLOT"
        case scatter3D = "PLTX"
        case surfacePlot3D = "SURFACEPLOT"
        case correlogram = "GCORRELATION"
        case pieChart = "PIECHART"
        case boxplot = "BOXPLOT", individualPlot = "INDPLOT", dotPlot = "DOTPLOT"
        case barChart = "NCHART", classicBarChart = "CHART"
        case pareto = "PARETO", fishbone = "FISHBONE"
        case processRunChart = "RUNCHART"
        case imrChart = "IMRCHART", individualsChart = "ICHART", movingRangeChart = "MRCHART"
        case xbarRangeChart = "XRCHART", xbarDeviationChart = "XSCHART"
        case xbarChart = "XBARCHART", rangeChart = "RCHART", deviationChart = "SCHART"
        case cChart = "CCHART", pChart = "PCHART", npChart = "NPCHART", uChart = "UCHART"
        case pPrimeChart = "PPRIMECHART", uPrimeChart = "UPRIMECHART"
        case cusum = "CUSUM"
        case vMask = "VMASK"
        case ewma = "EWMACHART"
        case movingAverageChart = "MACHART"
        case zoneChart = "ZONE"
        case generalizedVarianceChart = "GENVAR"
        case hotellingChart = "TSQUARED"
        case combinedMultivariateChart = "TSGV"
        case multivariateEWMAChart = "MEWMA"
        case decomposition = "DECOMP", holtWinters = "TSWINT", arima = "ARIMA"
        case automaticARIMA = "ATARIMA", alternativeARIMA = "AAMODEL"
        case autocorrelation = "ACF", partialAutocorrelation = "PACF", crossCorrelation = "CCF"
        case dickeyFuller = "ADF"
        case boxCoxTimeSeries = "TBOXCOX"
        case binomialCapability = "BCAPA", poissonCapability = "PCAPA"
        case nonparametricCapability = "NPCAPA"
        case nonnormalCapability = "NNCAPA"
        case multipleNonnormalCapability = "MNCAPA"
        case nonnormalSixpack = "NNSIXPACK"
        case normalCapability = "CAPA"
        case multipleNormalCapability = "MCAPA"
        case betweenWithinCapability = "BWCAPA"
        case betweenWithinSixpack = "BWSIXPAC"
        case normalSixpack = "SIXPACK"
        case johnson = "JOHNSON"
        case distributionIdentification = "DCAPA"
        case reliabilityDistributionID = "RDIDENTIFICATION"
        case intervalDistributionID = "IDIDENTIFICATION"
        case intervalDistributionOverview = "IDOVIEW"
        case warrantyData = "TWARRANTY"
        case reliabilityDistributionOverview = "RDOVIEW"
        case reliabilityLifeTest = "LTEST"
        case intervalLifeTest = "LTABLE"
        case warrantyPrediction = "WPREDICTIONS"
        case nonparametricGrowth = "NGROWTH"
        case parametricGrowth = "PGROWTH"
        case probit = "PROBIT"
        case lifeRegression = "LREGRESSION"
        case coxRegression = "COXREGRESSION"
        case automatedCapability = "ATCAPA"
        case toleranceIntervals = "TOLINTERVALS", nonnormalToleranceIntervals = "NNTINTERVALS"
        case toleranceSampleSize = "SSTI"
        case power = "POWER"
        case demonstrationTestPlan = "DTESTPLAN"
        case estimationTestPlan = "ETESTPLAN"
        case acceleratedTestPlan = "ALTTESTPLAN"
        case acceptanceSampling = "AASA"
        case variableAcceptanceSampling = "VASAMPLING"
        case acceptanceDecision = "ARDECISION"
        case gageWorksheet = "GAWORKSHEET"
        case twoLevelFactorial = "FFDESIGN"
        case plackettBurman = "PBDESIGN"
        case generalFactorialDesign = "FDESIGN"
        case boxBehnkenDesign = "BBDESIGN"
        case definitiveScreeningDesign = "DSDESIGN"
        case centralCompositeDesign = "CCDESIGN"
        case factorialAnalysis = "FFACTORIAL"
        case variabilityPreprocessing = "VPREPROCESS"
        case variabilityFactorialAnalysis = "VFACTORIAL"
        case factorialPlots = "FACPLOT"
        case responseSurface = "RSREG"
        case definitiveScreening = "SCREEN"
        case binaryDefinitiveScreening = "BSCREEN"
        case generalFactorialAnalysis = "GFACTORIAL"
        case binaryFactorialAnalysis = "BFFACTORIAL"
        case generalBinaryFactorialAnalysis = "BGFACTORIAL"
        case gageRR = "GAGERR"
        case emp = "WHEELER"
        case expandedGage = "MGAGE"
        case typeOneGage = "TOGAGE"
        case gageLinearity = "LNGAGE"
        case gageRunChart = "RNGAGE"
        case attributeGage = "LONGMETHOD"
        case attributeAgreement = "ATGAGE"
        case nestedGageRR = "NTGAGE"

        var seriesMethod: SeriesCorrelations.Method? {
            switch self {
            case .autocorrelation: .autocorrelation
            case .partialAutocorrelation: .partial
            case .crossCorrelation: .cross
            default: nil
            }
        }
        case add = "ADD", subtract = "SUBTRACT", multiply = "MULTIPLY"
        case printData = "PRINT", name = "NAME", eigen = "EIGEN", invert = "INVERT", defineMatrix = "DEFINE", diagonal = "DIAGONAL", transpose = "TRANSPOSE"
        case principalComponents = "PCA", factorAnalysis = "FACTOR", copy = "COPY", calculate = "LET"
        case formula = "FORMULA", removeFormula = "RFORMULA"
        case automaticFormulas = "CFAUTOMATICALLY", manualFormulas = "CFMANUALLY", formulasNow = "CFNOW"

        init?(_ input: String) {
            if input == "TABLES" { self = .table }
            else if input == "WAFER" { self = .waferPlot }
            else if let full = Self(rawValue: input) { self = full }
            else if let short = Self.allCases.first(where: { $0.rawValue.prefix(4) == input }) { self = short }
            else { return nil }
        }
    }

    private struct AtLine: LocalizedError {
        let number: Int
        let detail: String
        var errorDescription: String? { "Строка \(number). \(detail)" }
    }

    public static func executeInBackground(_ source: String, workbook: Workbook, sheetID: Int,
                                           availableModels: [AnalysisRun] = [],
                                           precedingHistory: [Record] = []) async throws -> Result {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let worker = Thread {
                    do {
                        let result = try execute(source, workbook: workbook, sheetID: sheetID,
                                                 availableModels: availableModels, precedingHistory: precedingHistory) {
                            if cancelled.withLock({ $0 }) { throw CancellationError() }
                        }
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                // The optimized dispatcher exceeds the stack of Swift's cooperative workers.
                worker.stackSize = 4 * 1024 * 1024
                worker.qualityOfService = .userInitiated
                worker.start()
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    public static func execute(_ source: String, workbook: Workbook, sheetID initialSheetID: Int,
                               availableModels: [AnalysisRun] = [], precedingHistory: [Record] = [],
                               cancellation: () throws -> Void = {}) throws -> Result {
        var sheetID = initialSheetID
        guard var sheet = workbook.sheets.first(where: { $0.id == sheetID }) else {
            throw SigmaError.invalid("Выберите активный лист.")
        }
        var working = workbook
        var reports: [AnalysisRun] = []
        var history: [Record] = []
        var graphExports: [GraphExport] = []
        var lastColumnID: String?
        var updatesFormulaModeOrAllSheets = false
        var pending: Command?
        var currentLine = 0
        let historyTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        let lastConstantMode = precedingHistory.reversed().lazy.compactMap { record in
            Verb(record.text.trimmingCharacters(in: historyTrim).uppercased())
        }.first { $0 == .regressionConstant || $0 == .noRegressionConstant }
        var includeRegressionConstant = lastConstantMode != .noRegressionConstant
        func readData(_ header: SessionSyntax.Line, rows: ArraySlice<Substring>, historyText: String,
                      skip: Int = 0, limit: Int? = nil, decimalComma: Bool = false, format: FixedWidthReadFormat? = nil) throws {
            currentLine = header.number
            let args = Array(header.tokens.dropFirst())
            var draft = sheet
            if header.verb == "SET" || header.verb == "TSET" {
                guard args.count == 1 else { throw SigmaError.invalid("Укажите один столбец для \(header.verb).") }
                let id = try destination(args[0], in: &draft)
                var remaining = rows.dropFirst(skip)
                var kind: Column.Kind = header.verb == "TSET" ? .text : .numeric
                var cells: [Cell] = []
                if let format {
                    let kinds = format.kinds
                    guard let first = kinds.first, kinds.allSatisfy({ $0 == first }) else {
                        throw SigmaError.invalid("Поля FORMAT для SET должны быть одного типа.")
                    }
                    kind = first
                    var record = 0
                    while cells.count < (limit ?? Int.max), let raw = remaining.popFirst() {
                        try cancellation()
                        record += 1
                        let next = try format.read(raw, remaining: &remaining, decimalComma: decimalComma, row: record)
                        let count = min(next.count, (limit ?? Int.max) - cells.count)
                        guard count <= WorkbookReading.maxCells - cells.count else { throw SigmaError.invalid("Превышен размер SET.") }
                        cells.append(contentsOf: next.prefix(count))
                    }
                } else {
                    cells = try SessionPattern.values(remaining, sheet: sheet, text: kind == .text, decimalComma: decimalComma,
                                                      limit: limit, cancellation: cancellation)
                }
                let output = Column(id: id, name: id, kind: kind, values: cells, storedRowCount: cells.count,
                                    dateDisplay: kind == .dateSerial ? .date : nil)
                try draft.storeAnalysisColumns([output], replacing: [id])
                try working.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
                sheet = working.sheets.first(where: { $0.id == sheetID }) ?? draft
                history.append(Record(text: historyText, worksheet: sheet.name))
                return
            }
            let matrix = args.count == 3 ? try matrixNumber(args[2], in: sheet) : nil
            var destinations: [String] = []
            let height: Int?
            let width: Int
            if matrix != nil {
                guard let r = try scalarArgument(args[0], sheet: sheet).flatMap(Int.init(exactly:)),
                      let c = try scalarArgument(args[1], sheet: sheet).flatMap(Int.init(exactly:)),
                      r > 0, c > 0, r <= WorkbookReading.maxCells / c else {
                    throw SigmaError.invalid("Укажите допустимые размеры матрицы.")
                }
                height = r
                width = c
            } else {
                let columns = try expandColumns(args)
                guard (1...2048).contains(columns.count) else { throw SigmaError.invalid("Укажите столбцы назначения.") }
                destinations = try columns.map { try destination($0, in: &draft) }
                guard Set(destinations).count == destinations.count else { throw SigmaError.invalid("Столбцы назначения READ должны различаться.") }
                height = nil
                width = destinations.count
            }
            if let format {
                let kinds = format.kinds
                guard kinds.count == width, matrix == nil || kinds.allSatisfy({ $0 == .numeric }) else {
                    throw SigmaError.invalid("Поля FORMAT должны соответствовать столбцам или числовым полям матрицы.")
                }
                var columns = kinds.enumerated().map { index, kind in
                    let id = matrix == nil ? destinations[index] : "C" + String(index + 1)
                    return Column(id: id, name: id, kind: kind, values: [], dateDisplay: kind == .dateSerial ? .date : nil)
                }
                var row = 0
                var remaining = rows.dropFirst(skip)
                while row < (limit ?? Int.max), let raw = remaining.popFirst() {
                    try cancellation()
                    guard row < WorkbookReading.maxCells / width, height.map({ row < $0 }) ?? true else {
                        throw SigmaError.invalid("Превышен размер ввода READ.")
                    }
                    let cells = try format.read(raw, remaining: &remaining, decimalComma: decimalComma, row: row + 1)
                    for index in columns.indices { columns[index].values.append(cells[index]) }
                    row += 1
                }
                if let matrix, let height {
                    guard row == height else { throw SigmaError.invalid("Число строк не соответствует размеру матрицы.") }
                    draft.setMatrix(columns.map(\.numbers), id: matrix)
                } else {
                    for index in columns.indices { columns[index].storedRowCount = row }
                    try draft.storeAnalysisColumns(columns, replacing: destinations)
                }
            } else {
                var values = Array(repeating: [Double?](), count: width)
                var row = 0
                for raw in rows.dropFirst(skip) {
                    try cancellation()
                    if let limit, row == limit { break }
                    let line = raw.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
                    if line.isEmpty { continue }
                    if line.uppercased() == "END" || line.uppercased() == "END." { break }
                    let fields = line.split { $0.isWhitespace || (!decimalComma && $0 == ",") }
                    var numbers: [Double?] = []
                    for field in fields {
                        if field == "*" { numbers.append(nil) }
                        else if let number = Double(decimalComma ? field.replacingOccurrences(of: ",", with: ".") : String(field)) {
                            guard number.isFinite else { throw SigmaError.invalid("Нечисловое значение в строке данных \(row + 1).") }
                            numbers.append(number)
                        } else if try matrix != nil || SessionCalculator.constantID(.init(value: String(field))) != nil {
                            throw SigmaError.invalid("Ожидается число или * в строке данных \(row + 1).")
                        } else if numbers.isEmpty, field == fields.first, Verb(String(field).uppercased()) != nil {
                            throw SigmaError.invalid("Строка данных READ начинается с команды.")
                        }
                    }
                    if numbers.isEmpty && matrix == nil { continue }
                    guard numbers.count <= width, row < WorkbookReading.maxCells / width,
                          height.map({ row < $0 && numbers.count == width }) ?? true else {
                        throw SigmaError.invalid("Размер строки данных \(row + 1) или объём ввода не соответствует READ.")
                    }
                    for col in 0..<width { values[col].append(col < numbers.count ? numbers[col] : nil) }
                    row += 1
                }
                if let matrix, let height {
                    guard row == height else { throw SigmaError.invalid("Прочитано строк: \(row). Ожидалось: \(height).") }
                    draft.setMatrix(values, id: matrix)
                } else {
                    let output = zip(destinations, values).map { id, cells in
                        Column(id: id, name: id, kind: .numeric, values: cells.map { $0.map(Cell.number) ?? .missing }, storedRowCount: row)
                    }
                    try draft.storeAnalysisColumns(output, replacing: destinations)
                }
            }
            try working.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
            if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
            history.append(Record(text: historyText, worksheet: sheet.name))
        }
        func apply(_ command: Command, inline: ArraySlice<Substring>? = nil, historyText: String? = nil) throws {
            currentLine = command.main.number
            let verb = command.main.tokens.first?.quoted == false ? Verb(command.main.verb) : nil
            if command.main.verb == "INFO", command.main.tokens.first?.quoted == false {
                reports.append(try worksheetInfo(command, sheet: sheet, manual: working.usesManualFormulas, cancellation: cancellation))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["TEXT", "NUMERIC", "NUME"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                var draft = sheet
                let written = try convertWorksheetColumns(command, sheet: &draft, cancellation: cancellation)
                try working.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
                sheet = working.sheets.first(where: { $0.id == sheetID }) ?? draft
                lastColumnID = written
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["SUBSET", "SUBS"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                try subsetWorksheet(command, source: sheet, workbook: &working, cancellation: cancellation)
                updatesFormulaModeOrAllSheets = true
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["SPLIT", "SPLI"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                try splitWorksheet(command, source: sheet, workbook: &working, cancellation: cancellation)
                updatesFormulaModeOrAllSheets = true
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["ERASE", "ERAS"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                var draft = sheet
                try eraseVariables(command, sheet: &draft, cancellation: cancellation)
                try working.replaceSheet(draft, cancellation: cancellation)
                sheet = working.sheets.first(where: { $0.id == sheetID }) ?? draft
                lastColumnID = nil
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["DELETE", "DELE"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                var draft = sheet
                try deleteRows(command, sheet: &draft)
                try working.replaceSheet(draft, cancellation: cancellation)
                sheet = working.sheets.first(where: { $0.id == sheetID }) ?? draft
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["VORDER", "VORD", "CFORMAT", "CFOR", "FNUMERIC", "FNUM"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                var draft = sheet
                if command.main.verb.hasPrefix("FNUM") {
                    try formatNumericColumns(command, sheet: &draft)
                } else if command.main.verb.hasPrefix("CFOR") {
                    try applyConditionalFormat(command, sheet: &draft)
                } else {
                    try setValueOrder(command, sheet: &draft)
                }
                try working.replaceSheet(draft, cancellation: cancellation)
                sheet = draft
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["MERGE", "MERG", "RMERGE", "RMER"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                if let note = try mergeWorksheets(command, active: sheet, workbook: &working, cancellation: cancellation) {
                    reports.append(note)
                }
                updatesFormulaModeOrAllSheets = true
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["WSTACK", "WSTA"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                if let summary = try stackWorksheets(command, active: sheet, workbook: &working, cancellation: cancellation) {
                    reports.append(summary)
                }
                if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                updatesFormulaModeOrAllSheets = true
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["SORT", "STACK", "STAC", "UNSTACK", "UNST"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                if command.main.verb == "SORT" {
                    try sortColumns(command, source: sheet, workbook: &working, cancellation: cancellation)
                } else if ["UNSTACK", "UNST"].contains(command.main.verb) {
                    try unstackColumns(command, source: sheet, workbook: &working, cancellation: cancellation)
                } else {
                    try stackColumns(command, source: sheet, workbook: &working, cancellation: cancellation)
                }
                if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                updatesFormulaModeOrAllSheets = true
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["ROWTOC", "ROWT", "DSET", "MESH", "INDICATOR", "RANK", "CENTER", "CENT", "CONCATENATE", "CONC", "DROUND", "DROU"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                var draft = sheet
                let output: [Column]
                if ["ROWTOC", "ROWT"].contains(command.main.verb) {
                    output = try stackRows(command, sheet: &draft, cancellation: cancellation)
                } else if ["DROUND", "DROU"].contains(command.main.verb) {
                    output = [try roundDates(command, sheet: &draft, cancellation: cancellation)]
                } else if ["CENTER", "CENT"].contains(command.main.verb) {
                    output = try centeredColumns(command, sheet: &draft, cancellation: cancellation)
                } else if ["CONCATENATE", "CONC"].contains(command.main.verb) {
                    output = [try concatenateColumns(command, sheet: &draft, cancellation: cancellation)]
                } else if command.main.verb == "RANK" {
                    guard command.main.tokens.count == 3, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                        throw SigmaError.invalid("Укажите исходный столбец и столбец для рангов.")
                    }
                    let source = try column(command.main.tokens[1], in: sheet)
                    guard source.kind == .numeric else { throw SigmaError.invalid("Для RANK укажите числовой столбец.") }
                    let id = try destination(command.main.tokens[2], in: &draft, allowBareName: true)
                    let ranks = try RankTests.worksheetRanks(source.values.prefix(source.dataRowCount), cancellation: cancellation)
                    output = [Column(id: id, name: id, kind: .numeric, values: ranks, storedRowCount: ranks.count)]
                } else if command.main.verb == "INDICATOR" {
                    output = try indicatorColumns(command, sheet: &draft, cancellation: cancellation)
                } else if command.main.verb == "MESH" {
                    output = try meshColumns(command, sheet: &draft, cancellation: cancellation)
                } else {
                    guard command.main.tokens.count == 2 else { throw SigmaError.invalid("Укажите столбец для DSET.") }
                    let id = try destination(command.main.tokens[1], in: &draft)
                    output = [try datePattern(command, id: id, sheet: sheet, cancellation: cancellation)]
                }
                try draft.storeAnalysisColumns(output, replacing: output.map(\.id))
                try working.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
                sheet = working.sheets.first(where: { $0.id == sheetID }) ?? draft
                lastColumnID = output.last?.id
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if ["READ", "SET", "TSET"].contains(command.main.verb), command.main.tokens.first?.quoted == false {
                let clauses = command.subcommands.filter { !$0.tokens.isEmpty }
                var fileToken: Token?, skipped: Int?, limit: Int?, decimal: String?
                var format: FixedWidthReadFormat?
                for clause in clauses {
                    if command.main.verb == "TSET", clause.verb != "FILE" {
                        throw SigmaError.invalid("TSET поддерживает подкоманду FILE.")
                    }
                    if clause.verb == "FORMAT" {
                        guard format == nil, clause.tokens.dropFirst().allSatisfy({ !$0.quoted }) else {
                            throw SigmaError.invalid("Проверьте подкоманду FORMAT.")
                        }
                        format = try FixedWidthReadFormat(clause.tokens.dropFirst().map(\.value).joined())
                        continue
                    }
                    guard clause.tokens.count == 2 else { throw SigmaError.invalid("Для \(clause.verb) укажите один аргумент.") }
                    let value = clause.tokens[1]
                    switch clause.verb {
                    case "FILE" where fileToken == nil: fileToken = value
                    case "NOBS" where limit == nil, "SKIP" where skipped == nil:
                        guard let count = try scalarArgument(value, sheet: sheet).flatMap(Int.init(exactly:)), count >= 0 else {
                            throw SigmaError.invalid("Укажите неотрицательное целое число для \(clause.verb).")
                        }
                        if clause.verb == "NOBS" { limit = count } else { skipped = count }
                    case "DECIMAL" where decimal == nil, "DECI" where decimal == nil:
                        guard value.quoted, [".", ","].contains(value.value) else { throw SigmaError.invalid("Укажите десятичный знак в кавычках.") }
                        decimal = value.value
                    default: throw SigmaError.invalid("Неподдерживаемая или повторная подкоманда READ: \(clause.verb).")
                    }
                }
                if let inline {
                    guard decimal == nil || command.main.verb == "SET" else { throw SigmaError.invalid("DECIMAL применяется только при чтении из файла.") }
                    try readData(command.main, rows: inline, historyText: historyText ?? command.text,
                                 skip: skipped ?? 0, limit: limit, decimalComma: decimal == ",", format: format)
                    return
                }
                guard let token = fileToken else { throw SigmaError.invalid("Для чтения данных из файла укажите FILE.") }
                let path: String
                if token.quoted { path = token.value }
                else if let id = try SessionCalculator.constantID(token), let text = sheet.constants?[id]?.text { path = text }
                else { throw SigmaError.invalid("Укажите путь в кавычках или текстовую константу.") }
                guard !path.isEmpty else { throw SigmaError.invalid("Укажите путь к файлу данных.") }
                let url = URL(fileURLWithPath: path)
                let file = url.pathExtension.isEmpty && !FileManager.default.fileExists(atPath: url.path) ? url.appendingPathExtension("dat") : url
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw SigmaError.invalid("Выберите обычный текстовый файл данных.") }
                guard var text = String(data: try WorkbookReading.fileData(file), encoding: .utf8) else {
                    throw SigmaError.invalid("Ожидается текстовый файл UTF-8.")
                }
                if text.first == "\u{FEFF}" { text.removeFirst() }
                var records = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...]
                if records.last?.isEmpty == true { records = records.dropLast() }
                try readData(command.main, rows: records,
                             historyText: command.text, skip: skipped ?? 0, limit: limit, decimalComma: decimal == ",", format: format)
                return
            }
            if let verb, verb == .regressionConstant || verb == .noRegressionConstant {
                guard command.main.tokens.count == 1, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                    throw SigmaError.invalid("Команда \(verb.rawValue) выполняется без аргументов.")
                }
                includeRegressionConstant = verb == .regressionConstant
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .fittedLine {
                let source = sheet
                var draft = source
                let (report, export, stored) = try fittedLine(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(report)
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if let verb, [.automaticFormulas, .manualFormulas, .formulasNow].contains(verb) {
                guard command.main.tokens.count == 1, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                    throw SigmaError.invalid("Команда \(verb.rawValue) выполняется без аргументов.")
                }
                if verb == .formulasNow {
                    guard working.usesManualFormulas else {
                        throw SigmaError.invalid("Команда CFNOW доступна в режиме ручного пересчёта формул.")
                    }
                    try working.recalculateFormulas(cancellation: cancellation)
                } else {
                    try working.setFormulaCalculation(manual: verb == .manualFormulas, cancellation: cancellation)
                }
                if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                updatesFormulaModeOrAllSheets = true
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .transpose {
                let sourceName = sheet.name
                let oldCount = working.sheets.count
                let last = try transpose(command, source: sheet, workbook: &working, cancellation: cancellation)
                if working.sheets.count != oldCount, let added = working.sheets.last {
                    sheetID = added.id
                    sheet = added
                    lastColumnID = nil
                    updatesFormulaModeOrAllSheets = true
                } else if let updated = working.sheets.first(where: { $0.id == sheetID }) {
                    sheet = updated
                    if let last { lastColumnID = last }
                }
                history.append(Record(text: command.text, worksheet: sourceName))
                return
            }
            if verb == .multipleLags {
                let lags = try multipleLags(command, source: sheet, cancellation: cancellation)
                if lags.newSheet {
                    let existing = Set(working.sheets.map(\.name))
                    let name = "Лаги"
                    var candidate = name, suffix = 2
                    while existing.contains(candidate) {
                        candidate = "\(name) (\(suffix))"
                        suffix += 1
                    }
                    _ = try working.addSheet(name: candidate, columns: lags.columns)
                    updatesFormulaModeOrAllSheets = true
                } else {
                    var draft = sheet
                    try draft.storeAnalysisColumns(lags.columns)
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = sheet.columns.last?.id
                }
                if let report = lags.report { reports.append(report) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .histogram {
                reports += try histogramReports(command, sheet: sheet, cancellation: cancellation)
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .heatmap {
                reports.append(try heatmap(command, sheet: sheet, cancellation: cancellation))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .barChart || verb == .classicBarChart {
                reports += try barCharts(command, classic: verb == .classicBarChart, sheet: sheet, cancellation: cancellation)
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .fishbone {
                let (report, export) = try Fishbone.report(command, in: sheet, cancellation: cancellation)
                reports.append(report)
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .pareto {
                reports.append(try pareto(command, sheet: sheet, cancellation: cancellation))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if let verb, let method = TimeWeightedCharts.Method(rawValue: verb.rawValue) {
                reports.append(try timeWeightedChart(command, method: method, sheet: sheet, cancellation: cancellation))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if let verb, let method = MultivariateControlChart.Method(rawValue: verb.rawValue) {
                reports.append(try multivariateControlChart(command, method: method, sheet: sheet, cancellation: cancellation))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .processRunChart {
                reports += try processRunCharts(command, sheet: sheet, cancellation: cancellation)
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if let verb, [.boxplot, .individualPlot, .dotPlot].contains(verb) {
                let (report, export) = try categoryPlot(command, arguments: Array(command.main.tokens.dropFirst()),
                                                        sheet: sheet, verb: verb, cancellation: cancellation)
                reports.append(report)
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .timeSeriesPlot || verb == .areaGraph {
                let source = sheet
                var draft = sheet
                let (result, path, column, sources) = try timeSeriesPlot(command, area: verb == .areaGraph,
                                                                        in: &draft, cancellation: cancellation)
                if draft != sheet {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = column
                }
                var report = result.report(in: source, sourceColumns: sources)
                if verb == .areaGraph { report.minitabCommandLines = command.text.components(separatedBy: .newlines) }
                reports.append(report)
                if let path { graphExports.append(GraphExport(path: path, plot: .timeSeries(result))) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .linePlot {
                let (graphs, exports) = try linePlot(command, sheet: sheet, cancellation: cancellation)
                reports += graphs
                graphExports += exports
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .scatter3D || verb == .surfacePlot3D {
                let (plots, export) = try scatterPlots3D(command, sheet: sheet, surface: verb == .surfacePlot3D,
                                                        cancellation: cancellation)
                reports += plots
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .contourPlot {
                let (plots, export) = try contourPlots(command, sheet: sheet, cancellation: cancellation)
                reports += plots
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .binomialCapability || verb == .poissonCapability {
                let source = sheet
                var draft = source
                let model = verb == .binomialCapability ? AttributeCapability.Model.binomial : .poisson
                let (results, export, stored) = try attributeCapability(command, model: model, sheet: &draft,
                                                                        cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports += results.map { $0.report(in: source) }
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .nonparametricCapability {
                let source = sheet
                var draft = source
                let (result, export, stored) = try nonparametricCapability(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if let verb, [.nonnormalCapability, .multipleNonnormalCapability, .nonnormalSixpack].contains(verb) {
                let source = sheet
                var draft = source
                let (results, export, stored) = try nonnormalCapability(command, sheet: &draft, verb: verb, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports += results.map { $0.report(in: source) }
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .typeOneGage {
                reports.append(try typeOneStudy(command, sheet: sheet, cancellation: cancellation).report(in: sheet))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .gageLinearity {
                reports.append(try linearityStudy(command, sheet: sheet, cancellation: cancellation))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .gageRunChart {
                reports.append(try gageChart(command, sheet: sheet, cancellation: cancellation).report(in: sheet))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .attributeGage {
                let source = sheet
                var draft = source
                let (result, stored) = try attributeGageStudy(command, sheet: &draft, cancellation: cancellation)
                if let stored {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .attributeAgreement {
                let result = try agreementStudy(command, sheet: sheet, cancellation: cancellation)
                if result.options.brief > 0 || result.options.withinGraph || result.options.standardGraph {
                    var report = result.report(in: sheet)
                    report.minitabCommandLines = command.text.components(separatedBy: .newlines)
                    reports.append(report)
                }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .estimationTestPlan {
                let result = try estimationTestPlan(command, sheet: sheet, cancellation: cancellation)
                reports.append(result.report(in: sheet))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .acceleratedTestPlan {
                let result = try acceleratedTestPlan(command, sheet: sheet, cancellation: cancellation)
                reports.append(result.report(in: sheet))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .demonstrationTestPlan {
                let result = try demonstrationTestPlan(command, sheet: sheet, cancellation: cancellation)
                reports.append(result.report(in: sheet))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .toleranceSampleSize {
                let source = sheet
                var draft = source
                let (result, stored) = try toleranceSampleSize(command, sheet: &draft, cancellation: cancellation)
                if let stored {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true,
                                             preservingRevisionWhenPadding: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .acceptanceDecision {
                let result = try acceptanceDecision(command, sheet: sheet)
                reports.append(result.report(in: sheet))
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if let verb, verb == .acceptanceSampling || verb == .variableAcceptanceSampling {
                let source = sheet
                var draft = source
                let (report, stored): (AnalysisRun, String?)
                if verb == .acceptanceSampling {
                    let (result, id) = try acceptanceSampling(command, sheet: &draft, cancellation: cancellation)
                    (report, stored) = (result.report(in: source), id)
                } else {
                    let (result, id) = try variableAcceptanceSampling(command, sheet: &draft, cancellation: cancellation)
                    (report, stored) = (result.report(in: source), id)
                }
                if let stored {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true,
                                             preservingRevisionWhenPadding: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(report)
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if let verb, verb == .toleranceIntervals || verb == .nonnormalToleranceIntervals {
                let source = sheet
                var draft = source
                let (intervals, stored) = try toleranceIntervals(command, nonnormal: verb == .nonnormalToleranceIntervals,
                                                                 sheet: &draft, cancellation: cancellation)
                if let stored {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true,
                                             preservingRevisionWhenPadding: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports += intervals.map { $0.report(in: source) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .gageWorksheet {
                let source = sheet
                var draft = source
                let (plan, stored, summary) = try gageWorksheet(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true,
                                             preservingRevisionWhenPadding: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                if summary { reports.append(plan.report(in: sheet)) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .twoLevelFactorial || verb == .plackettBurman {
                let (plan, save, brief) = try twoLevelFactorial(command, sheet: sheet, plackettBurman: verb == .plackettBurman,
                                                                cancellation: cancellation)
                if save {
                    sheetID = try plan.store(in: &working, worksheetID: sheetID, cancellation: cancellation)
                    if let created = working.sheets.first(where: { $0.id == sheetID }) { sheet = created }
                    updatesFormulaModeOrAllSheets = true
                    lastColumnID = nil
                }
                if brief > 0 { reports.append(plan.report(in: sheet, brief: brief, stored: save)) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .generalFactorialDesign {
                let (plan, save, brief) = try generalFactorialDesign(command, sheet: sheet, cancellation: cancellation)
                if save {
                    sheetID = try plan.store(in: &working, worksheetID: sheetID, cancellation: cancellation)
                    if let created = working.sheets.first(where: { $0.id == sheetID }) { sheet = created }
                    updatesFormulaModeOrAllSheets = true
                    lastColumnID = nil
                }
                if brief > 0 { reports.append(plan.report(in: sheet, brief: brief, stored: save)) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .definitiveScreeningDesign {
                let (plan, brief) = try definitiveScreeningDesign(command, sheet: sheet, cancellation: cancellation)
                sheetID = try plan.store(in: &working, worksheetID: sheetID, cancellation: cancellation)
                if let created = working.sheets.first(where: { $0.id == sheetID }) { sheet = created }
                updatesFormulaModeOrAllSheets = true
                lastColumnID = nil
                if brief > 0 { reports.append(plan.report(in: sheet, brief: brief, stored: true)) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if let verb, verb == .boxBehnkenDesign || verb == .centralCompositeDesign {
                let kind: ResponseSurfaceAnalysis.Kind = verb == .boxBehnkenDesign ? .boxBehnken : .centralComposite
                let (plan, save, brief) = try responseSurfaceDesign(command, kind: kind, sheet: sheet, cancellation: cancellation)
                if save {
                    sheetID = try plan.store(in: &working, worksheetID: sheetID, cancellation: cancellation)
                    if let created = working.sheets.first(where: { $0.id == sheetID }) { sheet = created }
                    updatesFormulaModeOrAllSheets = true
                    lastColumnID = nil
                }
                if brief > 0 { reports.append(plan.report(in: sheet, brief: brief, stored: save)) }
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .variabilityPreprocessing {
                var draft = sheet
                let stored = try preprocessVariability(command, sheet: &draft, cancellation: cancellation)
                try working.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
                sheet = working.sheets.first(where: { $0.id == sheetID }) ?? draft
                lastColumnID = stored
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .factorialAnalysis || verb == .variabilityFactorialAnalysis || verb == .binaryFactorialAnalysis || verb == .binaryDefinitiveScreening
                || verb == .generalFactorialAnalysis || verb == .generalBinaryFactorialAnalysis {
                let source = sheet
                var draft = source
                let screening = verb == .binaryDefinitiveScreening
                let binary = verb == .binaryFactorialAnalysis || verb == .generalBinaryFactorialAnalysis || screening
                let general = verb == .generalFactorialAnalysis || verb == .generalBinaryFactorialAnalysis
                let (results, stored) = try factorialAnalysis(command, binary: binary, general: general, screening: screening,
                                                              variability: verb == .variabilityFactorialAnalysis, sheet: &draft,
                                                              cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true,
                                             preservingRevisionWhenPadding: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports += results
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .expandedGage {
                let source = sheet
                var draft = source
                let (result, stored) = try expandedGageStudy(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .emp {
                let source = sheet
                var draft = source
                let (result, stored) = try empStudy(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                if !result.sections.isEmpty { reports.append(result.report(in: source)) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if let verb, verb == .gageRR || verb == .nestedGageRR {
                let source = sheet
                var draft = source
                let (result, stored) = try gageStudy(command, verb: verb, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .automatedCapability {
                let source = sheet
                var draft = source
                let (result, export, stored) = try automatedCapability(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .reliabilityLifeTest || verb == .intervalLifeTest {
                let source = sheet
                var draft = source
                let (result, stored) = try reliabilityLifeTest(command, sheet: &draft, interval: verb == .intervalLifeTest, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                if !result.tables.isEmpty || !result.plots.isEmpty { reports.append(result.report(in: source)) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .coxRegression {
                let source = sheet
                var draft = source
                let (result, stored) = try coxRegression(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                if !result.options.tables.isEmpty || result.options.survivalPlot || result.options.deviancePlot || result.options.andersenPlot
                    || !result.diagnosticPlots.isEmpty {
                    reports.append(result.report(in: source))
                }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .lifeRegression {
                let source = sheet
                var draft = source
                let (results, stored) = try lifeRegression(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             preservingRevisionWhenAddingConstants: true, cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports += results.filter {
                    $0.options.brief > 0 || !$0.graphs.isEmpty || $0.accelerationPlots?.isEmpty == false
                }.map { $0.report(in: source) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .probit {
                let source = sheet
                var draft = source
                let (result, stored) = try probit(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             preservingRevisionWhenAddingConstants: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                if result.options.brief > 0 || !result.options.graphs.isEmpty { reports.append(result.report(in: source)) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .parametricGrowth {
                let source = sheet
                var draft = source
                let (result, stored) = try parametricGrowth(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .nonparametricGrowth {
                let source = sheet
                var draft = source
                let (result, stored) = try nonparametricGrowth(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .warrantyPrediction {
                let source = sheet
                var draft = source
                let (result, stored) = try warrantyPrediction(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .warrantyData {
                let source = sheet
                var draft = source
                let stored = try warrantyData(command, sheet: &draft)
                try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                         cancellation: cancellation)
                if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                lastColumnID = stored
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .intervalDistributionID || verb == .intervalDistributionOverview {
                let source = sheet
                let request = try intervalDistributionRequest(command, sheet: sheet, overview: verb == .intervalDistributionOverview)
                let report: AnalysisRun
                if let mode = request.mode {
                    report = try ReliabilityDistributionOverview.runIntervals(request.inputs, by: request.group, mode: mode,
                        options: request.options, cancellation: cancellation).report(in: source)
                } else {
                    report = try IntervalReliability.run(request.inputs, by: request.group, options: request.options,
                        cancellation: cancellation).report(in: source)
                }
                if let columns = request.warrantyStorage {
                    var draft = source
                    try draft.storeAnalysisColumns(columns)
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = draft.columns.last?.id
                }
                reports.append(report)
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .reliabilityDistributionID || verb == .reliabilityDistributionOverview {
                let request = try reliabilityDistributionRequest(command, sheet: sheet, overview: verb == .reliabilityDistributionOverview)
                let report: AnalysisRun
                if let mode = request.mode {
                    report = try ReliabilityDistributionOverview.run(request.inputs, by: request.group, mode: mode,
                                                                      options: request.options, cancellation: cancellation).report(in: sheet)
                } else {
                    report = try ReliabilityDistributionID.run(request.inputs, by: request.group, options: request.options,
                                                                cancellation: cancellation).report(in: sheet)
                }
                reports.append(report)
                history.append(Record(text: command.text, worksheet: sheet.name))
                return
            }
            if verb == .distributionIdentification {
                let source = sheet
                var draft = source
                let (result, stored) = try distributionIdentification(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if let verb, [.normalCapability, .multipleNormalCapability, .betweenWithinCapability, .betweenWithinSixpack, .normalSixpack].contains(verb) {
                let source = sheet
                var draft = source
                let (results, export, stored) = try normalCapability(command, sheet: &draft, verb: verb, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports += results.map { $0.report(in: source) }
                if let export { graphExports.append(export) }
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .johnson {
                let source = sheet
                var draft = source
                let (result, stored) = try johnson(command, sheet: &draft, cancellation: cancellation)
                if draft != source {
                    try working.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                    lastColumnID = stored
                }
                reports.append(result.report(in: source))
                history.append(Record(text: command.text, worksheet: source.name))
                return
            }
            if verb == .alternativeARIMA {
                guard command.main.tokens.count == 3, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                    throw SigmaError.invalid("Для AAMODEL укажите ID подбора и номер альтернативной модели.")
                }
                let object = try seriesInteger(command.main.tokens[1], sheet: sheet)
                let rank = try seriesInteger(command.main.tokens[2], sheet: sheet)
                guard let report = (availableModels + reports).first(where: { $0.automaticARIMA?.objectID == object }),
                      let selection = report.automaticARIMA, let model = report.arima,
                      var original = working.sheets.first(where: { $0.id == report.worksheetID }) else {
                    throw SigmaError.invalid("В проекте нет указанного подбора ARIMA, сохранённого через SMODEL.")
                }
                let result = try AutomaticARIMA.select(rank: rank, result: selection, model: model, cancellation: cancellation)
                let followup = result.report(in: original)
                let outputs = result.alternativeColumns(selection.destinations, in: original)
                if !outputs.isEmpty {
                    try original.storeNumericColumns(outputs)
                    try working.replaceSheet(original, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true,
                                             cancellation: cancellation)
                    if original.id == sheetID {
                        if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                        lastColumnID = original.columns.last?.id
                    } else { updatesFormulaModeOrAllSheets = true }
                }
                reports.append(followup)
                history.append(Record(text: command.text, worksheet: original.name))
                return
            }
            let previous = sheet
            var draft = sheet
            let usesModel = verb == .prediction || verb == .automaticARIMA || verb == .meanComparisons || verb == .factorialPlots
            let models = usesModel ? availableModels + reports : []
            let effect = try evaluate(command, sheet: &draft, models: models, includeRegressionConstant: includeRegressionConstant,
                                      cancellation: cancellation)
            if draft != sheet {
                let preserve = verb.map {
                    [.tally, .correlation, .prediction, .regression, .generalLinearModel, .mixedEffects, .principalComponents, .factorAnalysis, .responseSurface, .definitiveScreening, .eigen, .invert, .defineMatrix, .diagonal, .copy, .clusterObservations, .clusterVariables, .kMeans, .discriminant, .correspondence, .multipleCorrespondence].contains($0)
                } ?? false
                let preserveSeries = verb?.seriesMethod != nil || verb == .movingAverage || verb == .trend
                    || verb == .singleExponential || verb == .doubleExponential || verb == .decomposition || verb == .holtWinters || verb == .arima
                    || verb == .automaticARIMA || verb == .boxCoxTimeSeries || verb == .responseSurface || verb == .definitiveScreening
                let meanTest = verb.map { [.oneT, .pairT, .twoT, .separateT, .oneZ].contains($0) } ?? false
                try working.replaceSheet(draft, preservingRevisionWhenAppending: preserve || preserveSeries || meanTest || verb == .power,
                                         preservingRevisionWhenPadding: verb == .correspondence || verb == .multipleCorrespondence || preserveSeries || meanTest,
                                         preservingRevisionWhenAddingConstants: verb == .regression, cancellation: cancellation)
                if let updated = working.sheets.first(where: { $0.id == sheetID }) { sheet = updated }
                if let column = effect.column { lastColumnID = column }
            }
            if let boxCox = effect.reports.first?.boxCoxTimeSeries, boxCox.inputsAreUnchanged(from: previous, to: sheet) {
                reports.append(boxCox.report(in: sheet))
            } else {
                reports += effect.reports
            }
            if verb == .crossCorrelation, let correlations = effect.reports.first?.seriesCorrelations,
               let clause = command.subcommands.first(where: { $0.verb == "GSAVE" || $0.verb == "GSAV" }) {
                graphExports.append(GraphExport(path: clause.tokens[1].value, plot: .correlations(correlations)))
            }
            history.append(Record(text: command.text, worksheet: sheet.name))
        }
        do {
            let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            var offset = 0
            func applyInline(_ command: Command) throws {
                let start = offset
                while offset < lines.count {
                    try cancellation()
                    let text = lines[offset].trimmingCharacters(in: .whitespaces).uppercased()
                    if text == "END" || text == "END." { break }
                    offset += 1
                }
                guard offset < lines.count else { throw SigmaError.invalid("Завершите ввод данных строкой END.") }
                let rows = lines[start..<offset]
                offset += 1
                try apply(command, inline: rows, historyText: lines[(command.main.number - 1)..<offset].joined(separator: "\n"))
            }
            while offset < lines.count {
                let raw = lines[offset]
                try cancellation()
                offset += 1
                currentLine = offset
                let line = try SessionSyntax.read(raw, number: currentLine)
                if line.tokens.isEmpty, line.ending == .newline { continue }
                if var open = pending {
                    if !line.tokens.isEmpty, open.subcommands.last?.ending == .newline {
                        throw SigmaError.invalid("Завершите предыдущую подкоманду точкой или точкой с запятой.")
                    }
                    open.subcommands.append(line)
                    if line.ending == .period {
                        if ["READ", "SET", "TSET"].contains(open.main.verb), !open.subcommands.contains(where: { $0.verb == "FILE" }) {
                            try applyInline(open)
                        } else { try apply(open) }
                        pending = nil
                    } else {
                        pending = open
                    }
                } else if !line.tokens.isEmpty {
                    let command = Command(main: line)
                    if ["READ", "SET", "TSET"].contains(line.verb), !line.tokens[0].quoted, line.ending != .subcommand {
                        try applyInline(command)
                        continue
                    }
                    if line.ending == .subcommand { pending = command }
                    else { try apply(command) }
                } else {
                    throw SigmaError.invalid("Нет команды перед знаком окончания.")
                }
            }
            if let pending {
                throw AtLine(number: pending.main.number, detail: "Завершите последнюю подкоманду точкой.")
            }
            return Result(workbook: working, worksheet: sheet, reports: reports, history: history, graphExports: graphExports, lastColumnID: lastColumnID,
                          issue: nil, updatesFormulaModeOrAllSheets: updatesFormulaModeOrAllSheets)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let issue = (error as? AtLine)?.localizedDescription
                ?? AtLine(number: currentLine, detail: error.localizedDescription).localizedDescription
            return Result(workbook: working, worksheet: sheet, reports: reports, history: history, graphExports: graphExports, lastColumnID: lastColumnID,
                          issue: issue, updatesFormulaModeOrAllSheets: updatesFormulaModeOrAllSheets)
        }
    }

    private static func probabilityDistribution(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let verb = command.main.verb == "INVC" ? "INVCDF" : command.main.verb
        let args = Array(command.main.tokens.dropFirst())
        let clauses = command.subcommands.filter { !$0.tokens.isEmpty }
        let clause = clauses.first
        let name = clause?.verb ?? "NORMAL"
        guard let distribution = ContinuousDistribution.allCases.first(where: {
            $0.rawValue == name || $0.rawValue.prefix(4) == name
        }) else { throw SigmaError.invalid("Выберите одно из доступных распределений.") }
        guard args.count <= 2, !args.isEmpty || distribution.isDiscrete && verb != "INVCDF" else {
            throw SigmaError.invalid("Укажите значение или столбец и, при необходимости, куда сохранить результат.")
        }
        let countMode = clauses.dropFirst().first
        if let countMode {
            guard clauses.count == 2, distribution.hasTrialCountMode, countMode.tokens.count == 1,
                  ["TOTAL", "TOTA", "NONEVENT", "NONE"].contains(countMode.verb) else {
                throw SigmaError.invalid("Проверьте подкоманду способа подсчёта испытаний.")
            }
        }
        let countTrials = distribution.hasTrialCountMode && !(countMode?.verb.hasPrefix("NONE") ?? false)
        let tokens = clause?.tokens.dropFirst() ?? []
        var table: DiscreteProbabilityTable?
        var sources: [String] = []
        if distribution == .discrete {
            guard tokens.count == 2 else { throw SigmaError.invalid("Укажите столбец значений и столбец вероятностей.") }
            let columns = try tokens.map { try column($0, in: sheet) }
            table = try DiscreteProbabilityTable(values: columns[0], probabilities: columns[1], cancellation: cancellation)
            sources = columns.map(\.id)
        }
        let parameters: [Double] = distribution == .discrete ? [] : try tokens.map {
            guard let number = try scalarArgument($0, sheet: sheet) else { throw SigmaError.invalid("Параметр распределения должен быть числом.") }
            return number
        }
        guard distribution != .fisher || (2...(verb == "PDF" ? 2 : 3)).contains(parameters.count),
              ![.student, .chiSquare].contains(distribution) || (1...(verb == "PDF" ? 1 : 2)).contains(parameters.count),
              parameters.count <= (distribution.thirdLabel == nil ? 2 : 3),
              ![.poisson, .geometric].contains(distribution) || parameters.count == 1, ![.triangular, .hypergeometric].contains(distribution) || parameters.count == 3,
              ![.negativeBinomial, .binomial, .integer].contains(distribution) || parameters.count == 2, distribution != .uniform || parameters.count != 1 else {
            throw SigmaError.invalid("Проверьте число параметров распределения.")
        }
        let first = parameters.first ?? distribution.defaults.first
        let second = parameters.count >= 2 ? parameters[1] : distribution.defaults.second
        let third = parameters.count == 3 ? parameters[2] : 0
        try distribution.validate(first: first, second: second, third: third)
        let offset = countTrials ? second : 0
        func calculate(_ operation: String, _ value: Double) throws -> Double {
            if let table { return table.calculate(operation, value) }
            let inverse = operation == "INVCDF"
            let result = try distribution.calculate(operation, x: inverse ? value : value - offset, first: first, second: second, third: third)
            return inverse ? result + offset : result
        }
        let input: SessionCalculator.Value
        var truncated = false
        if args.isEmpty {
            let cells: [Cell]
            if let table {
                cells = table.support
            } else {
                var lower = try calculate("INVCDF", 0)
                var upper = try calculate("INVCDF", 1)
                let maximumRows = WorkbookReading.maxCells / 2
                if !upper.isFinite || upper - lower >= Double(maximumRows) {
                    lower = try calculate("INVCDF", 0.00005)
                    upper = try calculate("INVCDF", 0.99995)
                    truncated = true
                }
                guard upper >= lower, upper - lower < Double(maximumRows),
                      let start = Int(exactly: lower), let end = Int(exactly: upper) else {
                    throw SigmaError.invalid("Таблица распределения слишком велика. Укажите столбец со значениями для расчёта.")
                }
                cells = try (start...end).map { value in
                    if value.isMultiple(of: 1024) { try cancellation() }
                    return .number(Double(value))
                }
            }
            input = .init(cells: cells, kind: .numeric, isScalar: false)
        } else if let scalar = try scalarArgument(args[0], sheet: sheet) {
            input = .scalar(scalar)
        } else {
            let source = try column(args[0], in: sheet)
            guard source.kind == .numeric else { throw SigmaError.invalid("Выберите числовой столбец.") }
            if !sources.contains(source.id) { sources.append(source.id) }
            input = .init(cells: Array(source.values.prefix(source.dataRowCount)), kind: .numeric, isScalar: false)
        }
        let output = try SessionCalculator.Value.rows([input], kind: .numeric, cancellation: cancellation) { row in
            guard let x = row[0].number else { return .missing }
            let result = try calculate(verb, x)
            return result.isFinite ? .number(result) : .missing
        }
        if args.count == 2 {
            if let k = try SessionCalculator.constantID(args[1]) {
                try sheet.storeValue(output, at: "K\(k)")
                return ([], nil)
            }
            let id = try destination(args[1], in: &sheet)
            try sheet.storeValue(output, at: id)
            return ([], id)
        }
        let heading = verb == "PDF" ? (distribution.isDiscrete ? "Вероятность" : "Плотность") : (verb == "CDF" ? "Накопленная вероятность" : "Квантиль")
        var report = AnalysisRun(title: heading + " — " + (distribution.fullTitle.prefix(1).lowercased() + distribution.fullTitle.dropFirst()), worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: args.prefix(1).map(\.text), parameters: [], metrics: [])
        var description = distribution == .uniform ? "Границы: \(first) … \(second)" : "\(distribution.labels.first) = \(first)" + (distribution.labels.second.map { ", \($0.lowercased()) = \(second)" } ?? "")
        if table != nil { description = "Значения: \(sources[0]), вероятности: \(sources[1])" }
        if distribution.hasTrialCountMode { description += countTrials ? ", все испытания" : ", только неудачи" }
        if truncated { description += ", диапазон квантилей 0,00005…0,99995" }
        var headers = [verb.hasPrefix("INV") ? "Вероятность" : "x", heading]
        var rows = zip(input.cells, output.cells).map { [$0, $1] }
        if distribution.isDiscrete && verb == "INVCDF" {
            headers = ["Заданная вероятность", "x", "Накопленная вероятность"]
            rows.removeAll(keepingCapacity: true)
            for (request, result) in zip(input.cells, output.cells) {
                try cancellation()
                guard let probability = request.number, let k = result.number else {
                    rows.append([request, .missing, .missing])
                    continue
                }
                let upper = try calculate("CDF", k)
                let minimum = distribution == .integer ? first : (distribution == .hypergeometric ? max(0, third - (first - second)) : offset)
                let predecessor: Double?
                if let table { predecessor = table.predecessor(of: k) }
                else { predecessor = k > minimum ? k - 1 : nil }
                if let predecessor, probability > 0, probability < upper {
                    let lower = try calculate("CDF", predecessor)
                    rows.append([request, .number(predecessor), .number(lower)])
                }
                rows.append([request, result, .number(upper)])
            }
        }
        report.minitabTables = [.init(section: nil, title: description + (distribution.thirdLabel.map { ", \($0.lowercased()) = \(third)" } ?? ""),
                                      headers: headers, rows: rows)]
        report.minitabCommandLines = [command.text]
        report.minitabSourceColumns = sources
        return ([report], nil)
    }

    private static func evaluate(_ command: Command, sheet: inout Worksheet, models: [AnalysisRun],
                                 includeRegressionConstant: Bool,
                                 cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        if command.main.tokens.first?.quoted == false, ["PDF", "CDF", "INVCDF", "INVC"].contains(command.main.verb) {
            return try probabilityDistribution(command, sheet: &sheet, cancellation: cancellation)
        }
        if command.main.tokens.first?.quoted == false, let statistic = ColumnStatistic.rowStatistic(command.main.verb) {
            let args = command.main.tokens.dropFirst()
            guard args.count >= 2, let output = args.last, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                throw SigmaError.invalid("Укажите исходные переменные и выходной столбец для построчной статистики.")
            }
            var inputs: [SessionCalculator.Value] = []
            var rowCount = 1
            for token in args.dropLast() {
                let expanded = try expandColumns([token])
                guard inputs.count + expanded.count <= 2048 else { throw Statistics.rangeError }
                for input in expanded {
                    if let scalar = try scalarArgument(input, sheet: sheet) {
                        inputs.append(.scalar(scalar))
                    } else {
                        let source = try column(input, in: sheet)
                        rowCount = max(rowCount, source.dataRowCount)
                        guard rowCount <= WorkbookReading.maxCells / (inputs.count + 1) else { throw Statistics.rangeError }
                        inputs.append(.init(cells: Array(source.values.prefix(source.dataRowCount)), kind: source.kind, isScalar: false))
                    }
                }
            }
            guard rowCount <= WorkbookReading.maxCells / inputs.count else { throw Statistics.rangeError }
            let value = try SessionCalculator.rowStatistic(statistic, inputs, cancellation: cancellation)
            let id = try destination(output, in: &sheet)
            try sheet.storeValue(value, at: id)
            return ([], id)
        }
        if command.main.tokens.first?.quoted == false,
           let statistic = ColumnStatistic(rawValue: command.main.verb) ?? ColumnStatistic.allCases.first(where: {
               $0.rawValue.prefix(4) == command.main.verb
           }) {
            let args = Array(command.main.tokens.dropFirst())
            guard (1...2).contains(args.count), command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                throw SigmaError.invalid("Укажите столбец и, при необходимости, константу для результата.")
            }
            let input = try column(args[0], in: sheet)
            let expression = "K1 = " + statistic.rawValue + "(" + input.id + ")"
            let value = try SessionCalculator.evaluate(expression, in: sheet, cancellation: cancellation).value
            var run = AnalysisRun(title: statistic.title + " — " + input.name, worksheet: sheet.name,
                                  worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                  inputs: [input.name], parameters: [], metrics: [])
            run.minitabTables = [.init(section: nil, title: nil, headers: [statistic.title],
                                       rows: [[value.scalarCell ?? .missing]])]
            run.minitabCommandLines = [command.text]
            run.minitabSourceColumns = [input.id]
            if args.count == 2 {
                let token = args[1]
                let named = sheet.constants?.first { token.quoted && $0.value.name?.caseInsensitiveCompare(token.value) == .orderedSame }
                if let id = try SessionCalculator.constantID(token) ?? named?.key {
                    try sheet.storeValue(value, at: "K" + String(id))
                } else {
                    guard token.quoted, !token.quotedTextValue, validVariableName(token.value), !token.value.isEmpty,
                          !sheet.displayVariables.contains(where: { $0.name.caseInsensitiveCompare(token.value) == .orderedSame }),
                          let id = (1...1000).first(where: { sheet.constants?[$0] == nil }) else {
                        throw SigmaError.invalid("Укажите константу K1–K1000 или допустимое имя в одинарных кавычках.")
                    }
                    try sheet.storeValue(value, at: "K" + String(id))
                    sheet.constants?[id]?.name = token.value
                }
            }
            return ([run], nil)
        }
        guard command.main.tokens.first?.quoted == false, let verb = Verb(command.main.verb) else {
            throw SigmaError.invalid("Команда \(command.main.verb) пока недоступна.")
        }
        var arguments = Array(command.main.tokens.dropFirst())
        if let method = ControlCharts.MeasurementMethod(rawValue: verb.rawValue) {
            return (try measurementControlCharts(command, method: method, in: sheet, cancellation: cancellation), nil)
        }
        if let kind = ControlChartKind.attributeKind(command: verb.rawValue) {
            return ([try attributeControlChart(command, kind: kind, in: sheet, cancellation: cancellation)], nil)
        }
        if verb == .oneZ {
            return try oneSampleZ(command, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if [.oneT, .pairT, .twoT, .separateT].contains(verb) {
            return try tTest(command, verb: verb, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .twoPoissonRates {
            return ([try twoPoissonRates(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .onePoissonRate {
            return ([try onePoissonRate(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .oneVariance {
            return ([try oneVariance(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .empiricalCDF {
            return (try empiricalCDF(command, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .probabilityPlot {
            return (try probabilityPlots(command, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .distributionPlot {
            return (try distributionPlot(command, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .marginalPlot || verb == .scatterPlot || verb == .bubblePlot {
            return (try xyPlots(command, verb: verb, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .binnedScatterPlot {
            return (try binnedScatterPlots(command, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .pieChart {
            return (try pieCharts(command, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .power {
            return try testPower(command, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .matrixPlot {
            return ([try matrixPlot(command, arguments: arguments, sheet: sheet)], nil)
        }
        if verb == .correlogram {
            return ([try correlogram(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .storeStats {
            let sources = try expandColumns(arguments).map { try column($0, in: sheet) }
            var groups: [Column] = [], seen = Set<String>()
            var requests: [(key: String, destinations: [Token])] = []
            let keys = StoredStatistics.metrics + ["BY", "GVALUES", "GIDS", "GLABELS", "NOEMPTY", "EXPAND", "MISSINGS"]
            for clause in command.subcommands where !clause.tokens.isEmpty {
                let args = Array(clause.tokens.dropFirst())
                let error = AtLine(number: clause.number, detail: "Проверьте подкоманду " + clause.verb + " для STATS.")
                let matches = keys.filter { $0.hasPrefix(clause.verb) }
                guard let key = keys.contains(clause.verb) ? clause.verb : (clause.verb.count >= 4 && matches.count == 1 ? matches.first : nil),
                      seen.insert(key).inserted else { throw error }
                switch key {
                case "BY":
                    guard !args.isEmpty else { throw error }
                    groups = try expandColumns(args).map { try column($0, in: sheet) }
                case "NOEMPTY", "MISSINGS", "EXPAND":
                    guard args.isEmpty else { throw error }
                default:
                    guard !args.isEmpty else { throw error }
                    requests.append((key, try expandColumns(args)))
                }
            }
            let keysToStore = requests.map(\.key)
            for request in requests {
                let groupOutput = StoredStatistics.groupOutputs.contains(request.key)
                guard request.destinations.count == (groupOutput ? groups.count : max(1, sources.count)) else {
                    throw SigmaError.invalid("Число выходных столбцов для " + request.key + " не соответствует числу переменных.")
                }
            }
            let output = try StoredStatistics.columns(sources: sources, groups: groups, requests: keysToStore,
                includeMissing: seen.contains("MISSINGS"), omitEmpty: seen.contains("NOEMPTY"), expand: seen.contains("EXPAND"),
                cancellation: cancellation)
            let ids = try requests.flatMap(\.destinations).map { try destination($0, in: &sheet) }
            try sheet.storeAnalysisColumns(output, replacing: ids)
            return ([], ids.last)
        }
        if verb == .categoricalGoodness {
            guard arguments.count <= 1 else { throw SigmaError.invalid("Укажите один столбец категорий для TCHISQUARE.") }
            let raw = try arguments.first.map { try column($0, in: sheet) }
            var sources = [raw].compactMap { $0 }, seen = Set<String>()
            var values: [String: [Double]] = [:], labels: [Cell]?
            for clause in command.subcommands where !clause.tokens.isEmpty {
                let args = Array(clause.tokens.dropFirst())
                let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для TCHISQUARE.")
                guard let key = ["OBSERVED", "LEVELS", "PROPORTIONS", "COUNTS", "GBAR", "GCHISQ", "PARETO", "RTABLE"]
                    .first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }), seen.insert(key).inserted else { throw invalid }
                if ["GBAR", "GCHISQ", "PARETO", "RTABLE"].contains(key) {
                    guard args.isEmpty else { throw invalid }
                    continue
                }
                if key == "PROPORTIONS" && args.isEmpty { continue }
                guard !args.isEmpty else { throw invalid }
                let cells: [Cell]
                if args.count == 1, !args[0].quotedTextValue, let source = try find(args[0], in: sheet) {
                    sources.append(source)
                    cells = Array(source.values.prefix(source.dataRowCount))
                } else {
                    cells = try args.map { token in
                        if let number = try scalarArgument(token, sheet: sheet) { return .number(number) }
                        if key == "LEVELS" && token.quoted { return .text(token.value) }
                        throw invalid
                    }
                }
                if key == "LEVELS" { labels = cells }
                else { values[key] = try cells.map { guard let value = $0.number else { throw invalid }; return value } }
            }
            guard !seen.contains("PARETO") || seen.contains("GCHISQ") else { throw SigmaError.invalid("PARETO применяется с GCHISQ.") }
            let report = try CategoricalGoodness.report(sheet: sheet, raw: raw, counts: values["OBSERVED"], labels: labels,
                probabilities: values["PROPORTIONS"], historical: values["COUNTS"], sources: sources,
                command: command.text, cancellation: cancellation)
            return ([report], nil)
        }
        if verb == .poissonGoodness {
            let variables = try expandColumns(arguments).map { try column($0, in: sheet) }
            var frequencies: [Column] = [], means: [Double] = [], seen = Set<String>(), meanSource: Column?
            for clause in command.subcommands where !clause.tokens.isEmpty {
                let args = Array(clause.tokens.dropFirst())
                let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для PGOODNESS.")
                guard let key = ["FREQUENCY", "MEAN", "GBAR", "GCHISQ", "PARETO", "RTABLE"].first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                      seen.insert(key).inserted else { throw invalid }
                switch key {
                case "FREQUENCY":
                    frequencies = try expandColumns(args).map { try column($0, in: sheet) }
                    guard frequencies.count == variables.count else { throw invalid }
                case "MEAN":
                    if args.count == 1, let source = try find(args[0], in: sheet) {
                        guard source.kind == .numeric else { throw invalid }
                        meanSource = source
                        means = try source.values.prefix(source.dataRowCount).map {
                            guard let value = $0.number else { throw invalid }
                            return value
                        }
                    } else {
                        means = try args.map { guard let value = try scalarArgument($0, sheet: sheet) else { throw invalid }; return value }
                    }
                    guard !means.isEmpty, means.count == 1 || means.count == variables.count else { throw invalid }
                default:
                    guard args.isEmpty else { throw invalid }
                }
            }
            guard !variables.isEmpty, !seen.contains("PARETO") || seen.contains("GCHISQ") else {
                throw SigmaError.invalid("Укажите переменные для PGOODNESS. PARETO применяется с GCHISQ.")
            }
            let reports = try variables.enumerated().map { i, source in
                var report = try PoissonGoodness.report(sheet: sheet, variable: source, frequency: frequencies.isEmpty ? nil : frequencies[i],
                    specifiedMean: means.isEmpty ? nil : means[means.count == 1 ? 0 : i], command: command.text, cancellation: cancellation)
                if let meanSource, report.minitabSourceColumns?.contains(meanSource.id) == false { report.minitabSourceColumns?.append(meanSource.id) }
                return report
            }
            return (reports, nil)
        }
        if verb == .graphicalSummary {
            let responses = try expandColumns(arguments).map { try column($0, in: sheet) }
            var groups: [Column] = [], confidence = 95.0
            var writes: [(String, [Token])] = [], seen = Set<String>()
            for clause in command.subcommands where !clause.tokens.isEmpty {
                let args = Array(clause.tokens.dropFirst())
                let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для GSUMMARY.")
                guard let key = ["BY", "CONFIDENCE", "SMCONF", "SSCONF"].first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                      seen.insert(key).inserted else { throw invalid }
                switch key {
                case "BY":
                    guard !args.isEmpty else { throw invalid }
                    groups = try expandColumns(args).map { try column($0, in: sheet) }
                case "CONFIDENCE":
                    guard args.count == 1, let level = try scalarArgument(args[0], sheet: sheet) else { throw invalid }
                    confidence = level
                default:
                    let targets = try expandColumns(args)
                    guard targets.count == 2 else { throw invalid }
                    writes.append((key, targets))
                }
            }
            let results = try GraphicalSummary.reports(sheet: sheet, responses: responses, groups: groups,
                confidence: confidence / 100, command: command.text, cancellation: cancellation)
            var output: [Column] = [], destinations: [Token] = []
            for (key, targets) in writes {
                for (index, target) in targets.enumerated() {
                    let values = results.map { (key == "SMCONF" ? $0.medianBounds : $0.deviationBounds)[index] }
                    output.append(Column(id: "", name: key, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing }))
                    destinations.append(target)
                }
            }
            return (results.map(\.report), try storeRectangularResults(output, in: &sheet, at: destinations))
        }
        if verb == .table {
            let axes = try expandColumns(arguments).map { try column($0, in: sheet) }
            var rows = min(axes.count, 1), cols = axes.count > 1 ? 1 : 0
            var margins = true
            var displayedMissing = Set<String>(), countedMissing = Set<String>()
            var frequency: Column?
            var measures: [TabulatedStatistics.Measure] = []
            let stats: [String: HeatmapAnalysis.Statistic] = [
                "MEANS": .mean, "MEDIANS": .median, "SUMS": .sum, "STDEV": .deviation,
                "MINIMUMS": .minimum, "MAXIMUMS": .maximum, "N": .count, "NMISSING": .missing, "NMISS": .missing
            ]
            for clause in command.subcommands where !clause.tokens.isEmpty {
                let args = Array(clause.tokens.dropFirst())
                let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для TABLE.")
                switch clause.verb {
                case "FREQUENCIES", "FREQ":
                    guard frequency == nil, args.count == 1 else { throw invalid }
                    frequency = try column(args[0], in: sheet)
                case "LAYOUT":
                    guard args.count == 2, let r = Int(args[0].value), let c = Int(args[1].value),
                          (0...axes.count).contains(r), (0...2).contains(c) else { throw invalid }
                    rows = r
                    cols = c
                case "DMISSING", "CMISSING":
                    let ids = try expandColumns(args).map { try column($0, in: sheet).id }
                    guard !ids.isEmpty, Set(ids).isSubset(of: Set(axes.map(\.id))) else { throw invalid }
                    displayedMissing.formUnion(ids)
                    if clause.verb == "CMISSING" { countedMissing.formUnion(ids) }
                case "ROWPERCENTS", "COLPERCENTS", "TOTPERCENTS":
                    guard args.isEmpty else { throw invalid }
                    let labels = ["ROWPERCENTS": "% строки", "COLPERCENTS": "% столбца", "TOTPERCENTS": "% общего итога"]
                    measures.append(.init(label: labels[clause.verb]!, column: nil, statistic: nil, percent: clause.verb))
                case "PERCENTILE", "PBETWEEN", "PEQUAL":
                    guard args.count >= 2, let token = args.last,
                          let statistic = WaferPlot.Statistic(rawValue: clause.verb) else { throw invalid }
                    let source = try column(token, in: sheet)
                    let numbers = try args.dropLast().map { arg -> Double in
                        guard let value = try scalarArgument(arg, sheet: sheet), value.isFinite else { throw invalid }
                        return value
                    }
                    var options = WaferPlot.Options()
                    options.statistic = statistic
                    switch statistic {
                    case .percentile:
                        guard numbers.count == 1 else { throw invalid }
                        options.percentile = numbers[0]
                    case .between:
                        guard numbers.count == 2 else { throw invalid }
                        options.first = numbers[0]
                        options.second = numbers[1]
                    default: options.equality = numbers
                    }
                    guard options.isValid, source.kind == .numeric else { throw invalid }
                    let label = statistic.label + " (" + numbers.map { String($0) }.joined(separator: ", ") + ") · " + source.name
                    measures.append(.init(label: label, column: source, statistic: nil, special: options))
                case "ITABLE", "NOALL", "COUNTS":
                    guard args.isEmpty else { throw invalid }
                    if clause.verb == "NOALL" { margins = false }
                    if clause.verb == "COUNTS" { measures.append(.init(label: "Частота", column: nil, statistic: nil)) }
                default:
                    let choices = clause.verb == "STATS" ? ["N", "MEANS", "STDEV"] : [clause.verb]
                    for choice in choices {
                        guard let stat = stats[choice], !args.isEmpty else { throw invalid }
                        for token in try expandColumns(args) {
                            let source = try column(token, in: sheet)
                            guard source.kind != .text || !stat.needsNumeric else { throw invalid }
                            measures.append(.init(label: stat.label + " · " + source.name, column: source, statistic: stat))
                        }
                    }
                }
            }
            if measures.isEmpty { measures.append(.init(label: "Частота", column: nil, statistic: nil)) }
            let report = try TabulatedStatistics.report(in: sheet, axes: axes, rowCount: rows, columnCount: cols,
                measures: measures, frequency: frequency, margins: margins, displayedMissing: displayedMissing, countedMissing: countedMissing,
                command: command.text, cancellation: cancellation)
            return ([report], nil)
        }
        if verb == .waferPlot {
            return (try waferPlots(command, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .variabilityChart || verb == .multiVari {
            return (try variabilityCharts(command, multiVari: verb == .multiVari, arguments: arguments, sheet: sheet, cancellation: cancellation), nil)
        }
        if verb == .parallelCoordinates {
            return ([try parallelCoordinates(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .correlation {
            return (try correlation(command, variables: expandColumns(arguments), sheet: &sheet, cancellation: cancellation), nil)
        }
        if verb == .tally {
            return try tally(command, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .crossTabulation {
            return ([try crossTabulation(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .stem {
            return ([try stem(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .outlierTest {
            return try outlierTest(command, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .normality {
            return try normality(command, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .twoVariances {
            return ([try twoVariances(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .equalVariances {
            return try equalVariances(command, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .intervalPlot {
            return ([try intervalPlot(command, arguments: arguments, sheet: sheet, cancellation: cancellation)], nil)
        }
        if verb == .oneProportion {
            return try oneProportion(command, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .twoProportions {
            return try proportionsTest(command, arguments: arguments, sheet: &sheet, cancellation: cancellation)
        }
        if let method = verb.seriesMethod {
            return try seriesCorrelation(command, method: method, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .movingAverage || verb == .singleExponential || verb == .doubleExponential || verb == .holtWinters {
            return try smoothSeries(command, method: verb, sheet: &sheet, cancellation: cancellation)
        }
        if verb == .trend { return try trend(command, sheet: &sheet, cancellation: cancellation) }
        if verb == .responseSurface || verb == .definitiveScreening {
            return try responseSurface(command, sheet: &sheet, screening: verb == .definitiveScreening, cancellation: cancellation)
        }
        if verb == .regression || verb == .generalLinearModel {
            return try regression(command, sheet: &sheet, defaultConstant: includeRegressionConstant,
                                  generalLinear: verb == .generalLinearModel, cancellation: cancellation)
        }
        if verb == .mixedEffects { return try mixedEffects(command, sheet: &sheet, cancellation: cancellation) }
        if verb == .meanComparisons { return ([try compareMeans(command, sheet: sheet, models: models, cancellation: cancellation)], nil) }
        if verb == .oneWayANOVA { return ([try oneWayANOVA(command, sheet: sheet, cancellation: cancellation)], nil) }
        if verb == .factorialPlots { return ([try factorialPlots(command, sheet: sheet, models: models, cancellation: cancellation)], nil) }
        if verb == .bestSubsets {
            return ([try bestSubsets(command, sheet: sheet, defaultConstant: includeRegressionConstant, cancellation: cancellation)], nil)
        }
        if verb == .decomposition { return try decomposition(command, sheet: &sheet, cancellation: cancellation) }
        if verb == .arima { return try arima(command, sheet: &sheet, cancellation: cancellation) }
        if verb == .automaticARIMA { return try automaticARIMA(command, sheet: &sheet, models: models, cancellation: cancellation) }
        if verb == .dickeyFuller { return ([try dickeyFuller(command, sheet: sheet, cancellation: cancellation)], nil) }
        if verb == .boxCoxTimeSeries { return try boxCoxTimeSeries(command, sheet: &sheet, cancellation: cancellation) }
        if verb == .lag || verb == .differences {
            guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }), (2...3).contains(arguments.count) else {
                throw SigmaError.invalid("Для \(verb.rawValue) укажите исходный и выходной столбцы. Лаг перед столбцами необязателен.")
            }
            let count = arguments.count == 3 ? try seriesInteger(arguments.removeFirst(), sheet: sheet) : 1
            let source = try column(arguments[0], in: sheet)
            let column = try verb == .lag ? SeriesTransforms.lag(source, by: count) : SeriesTransforms.differences(source, by: count, cancellation: cancellation)
            let id = try destination(arguments[1], in: &sheet)
            try sheet.storeAnalysisColumns([column], replacing: [id])
            return ([], id)
        }
        let alternative = [.binaryFittedLine, .generalizedLinear, .prediction, .principalComponents, .factorAnalysis,
                           .add, .subtract, .multiply, .printData, .name, .eigen, .invert, .defineMatrix, .diagonal, .copy, .clusterObservations, .clusterVariables, .kMeans, .discriminant, .itemAnalysis, .correspondence, .multipleCorrespondence].contains(verb) ? .twoSided
            : try parseAlternative(command, sheet: sheet, allowed: [.sign, .wilcoxon, .mannWhitney].contains(verb))
        var scalar: Double?
        if [.sign, .signInterval, .wilcoxon, .wilcoxonInterval, .runs, .mannWhitney].contains(verb),
           let first = arguments.first, let number = try scalarArgument(first, sheet: sheet) {
            scalar = number
            arguments.removeFirst()
        }
        let tokens = try expandColumns(arguments)
        let original = sheet
        func run(_ title: String, _ inputs: [String], _ parameters: [String] = [],
                 revision: UUID? = nil, median: OneSampleNonparametrics.Report? = nil,
                 ranks: RankTests.Result? = nil, friedman: FriedmanTest.Result? = nil,
                 mood: MoodMedianTest.Result? = nil) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: original.name, worksheetID: original.id,
                        worksheetRevision: revision ?? original.dataRevision, inputs: inputs, parameters: parameters,
                        metrics: [], rankTest: ranks, friedman: friedman, moodMedian: mood, oneSampleNonparametric: median)
        }
        switch verb {
        case .power, .empiricalCDF, .probabilityPlot, .distributionPlot, .marginalPlot, .scatterPlot, .binnedScatterPlot, .bubblePlot, .pieChart, .dotPlot, .matrixPlot, .correlogram, .parallelCoordinates, .variabilityChart, .multiVari, .storeStats, .categoricalGoodness, .poissonGoodness, .graphicalSummary, .table, .waferPlot, .contourPlot, .scatter3D, .surfacePlot3D, .correlation, .transpose, .oneT, .pairT, .twoT, .separateT, .oneZ, .oneProportion, .twoProportions, .oneVariance, .onePoissonRate, .twoPoissonRates, .twoVariances, .equalVariances, .outlierTest, .normality, .stem, .tally, .crossTabulation,
             .regression, .generalLinearModel, .mixedEffects, .meanComparisons, .bestSubsets, .fittedLine, .regressionConstant, .noRegressionConstant, .histogram, .intervalPlot, .boxplot, .individualPlot, .heatmap, .barChart, .classicBarChart, .pareto, .fishbone, .processRunChart, .imrChart, .individualsChart, .movingRangeChart, .xbarRangeChart, .xbarDeviationChart, .xbarChart, .rangeChart, .deviationChart, .cChart, .pChart, .npChart, .uChart, .pPrimeChart, .uPrimeChart, .cusum, .vMask, .ewma, .movingAverageChart, .zoneChart, .generalizedVarianceChart, .hotellingChart, .combinedMultivariateChart, .multivariateEWMAChart,
             .factorialAnalysis, .variabilityFactorialAnalysis, .variabilityPreprocessing, .responseSurface, .definitiveScreening, .binaryDefinitiveScreening, .binaryFactorialAnalysis, .coxRegression, .lifeRegression, .toleranceIntervals, .nonnormalToleranceIntervals, .toleranceSampleSize, .acceptanceSampling, .variableAcceptanceSampling, .acceptanceDecision, .demonstrationTestPlan, .estimationTestPlan, .acceleratedTestPlan, .reliabilityDistributionID, .intervalDistributionID, .intervalDistributionOverview, .warrantyData, .reliabilityDistributionOverview, .reliabilityLifeTest, .intervalLifeTest, .warrantyPrediction, .nonparametricGrowth, .parametricGrowth, .probit:
            throw SigmaError.invalid("Не удалось выполнить команду \(verb.rawValue).")
        case .twoLevelFactorial, .plackettBurman, .gageWorksheet, .expandedGage, .emp, .attributeAgreement, .attributeGage, .gageRunChart, .gageLinearity, .typeOneGage, .autocorrelation, .partialAutocorrelation, .crossCorrelation, .lag, .differences, .multipleLags, .movingAverage, .timeSeriesPlot, .areaGraph, .linePlot, .trend, .singleExponential, .doubleExponential, .decomposition, .holtWinters, .arima, .automaticARIMA, .alternativeARIMA, .dickeyFuller, .boxCoxTimeSeries, .binomialCapability, .poissonCapability, .nonparametricCapability, .nonnormalCapability, .multipleNonnormalCapability, .nonnormalSixpack, .normalCapability, .multipleNormalCapability, .betweenWithinCapability, .betweenWithinSixpack, .normalSixpack, .johnson, .distributionIdentification, .automatedCapability, .gageRR, .nestedGageRR:
            throw SigmaError.invalid("Не удалось выполнить команду \(verb.rawValue).")
        case .binaryFittedLine, .generalizedLinear:
            return try generalizedModel(command, fittedLine: verb == .binaryFittedLine, sheet: &sheet, cancellation: cancellation)
        case .generalFactorialDesign, .generalFactorialAnalysis, .generalBinaryFactorialAnalysis, .factorialPlots, .oneWayANOVA,
             .boxBehnkenDesign, .centralCompositeDesign, .definitiveScreeningDesign:
            throw SigmaError.invalid("Не удалось выполнить команду \(verb.rawValue).")
        case .prediction:
            return try predict(command, sheet: &sheet, models: models, cancellation: cancellation)
        case .multipleCorrespondence:
            return try multipleCorrespondence(command, variables: tokens, sheet: &sheet, cancellation: cancellation)
        case .correspondence:
            return try correspondence(command, variables: tokens, sheet: &sheet, cancellation: cancellation)
        case .itemAnalysis:
            return try itemAnalysis(command, variables: tokens, sheet: sheet, cancellation: cancellation)
        case .discriminant:
            return try discriminant(command, variables: tokens, sheet: &sheet, cancellation: cancellation)
        case .kMeans:
            return try kMeans(command, variables: tokens, sheet: &sheet, cancellation: cancellation)
        case .clusterObservations, .clusterVariables:
            return try cluster(command, variables: tokens, mode: verb == .clusterObservations ? .observations : .variables,
                               sheet: &sheet, cancellation: cancellation)
        case .factorAnalysis:
            return try factorAnalysis(command, variables: tokens, sheet: &sheet, cancellation: cancellation)
        case .principalComponents:
            return try principalComponents(command, variables: tokens, sheet: &sheet, cancellation: cancellation)
        case .automaticFormulas, .manualFormulas, .formulasNow:
            throw SigmaError.invalid("Команда \(verb.rawValue) относится ко всему проекту.")
        case .formula:
            let (token, expression) = try SessionCalculator.formulaAssignment(command.main.assignment ?? "")
            if let id = try SessionCalculator.constantID(token) {
                var constants = sheet.constants ?? [:]
                if constants[id] == nil { constants[id] = Worksheet.StoredConstant(value: nil) }
                sheet.constants = constants
                try sheet.assignFormula(expression, to: "K\(id)", cancellation: cancellation)
                return ([], nil)
            }
            let id = try destination(token, in: &sheet, allowBareName: true)
            try sheet.assignFormula(expression, to: id, cancellation: cancellation)
            return ([], id)
        case .removeFormula:
            guard !tokens.isEmpty else { throw SigmaError.invalid("Укажите столбцы или константы с формулами.") }
            let ids = try tokens.flatMap { token -> [String] in
                if let id = try SessionCalculator.constantID(token) { return ["K\(id)"] }
                if !token.quoted {
                    let endpoints = token.value.split(separator: "-", omittingEmptySubsequences: false)
                    if endpoints.count == 2,
                       let start = try SessionCalculator.constantID(Token(value: String(endpoints[0]))),
                       let end = try SessionCalculator.constantID(Token(value: String(endpoints[1]))) {
                        return stride(from: start, through: end, by: start <= end ? 1 : -1).map { "K\($0)" }
                    }
                }
                return [try column(token, in: sheet).id]
            }
            sheet.removeFormulas(for: ids)
            return ([], nil)
        case .add, .subtract, .multiply:
            guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }), (3...51).contains(tokens.count) else {
                throw SigmaError.invalid("Укажите операнды и одну переменную назначения.")
            }
            return ([], try arithmetic(verb, tokens: tokens, sheet: &sheet, cancellation: cancellation))
        case .covariance:
            return (try covariance(command, variables: tokens, sheet: &sheet, cancellation: cancellation), nil)
        case .printData:
            guard !tokens.isEmpty, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                throw SigmaError.invalid("Для PRINT укажите столбцы, константы или матрицы. FORMAT пока не поддерживается.")
            }
            var report = run("Отображение данных", tokens.map(\.text))
            var tables: [MinitabProjectTable] = []
            var columns: [Column] = []
            var remaining = WorkbookReading.maxCells
            func appendTable(title: String?, headers: [String], rowCount: Int, cell: (Int, Int) -> Cell) throws {
                guard rowCount <= remaining / headers.count else { throw SigmaError.invalid("Вывод PRINT превышает лимит ячеек.") }
                remaining -= rowCount * headers.count
                for start in stride(from: 0, to: headers.count, by: 2048) {
                    let range = start..<min(start + 2048, headers.count)
                    let rows = try (0..<rowCount).map { row in
                        if row.isMultiple(of: 256) { try cancellation() }
                        return range.map { cell(row, $0) }
                    }
                    tables.append(.init(section: nil, title: title, headers: Array(headers[range]), rows: rows))
                }
            }
            for token in tokens {
                try cancellation()
                if let id = try matrixNumber(token, in: sheet) {
                    guard let matrix = sheet.matrices?[id], let rows = matrix.first?.count else {
                        throw SigmaError.invalid("На листе нет матрицы M\(id).")
                    }
                    let title = sheet.matrixName(id).map { "M\(id) · " + $0 } ?? "M\(id)"
                    try appendTable(title: title, headers: matrix.indices.map { String($0 + 1) }, rowCount: rows) { row, col in
                        matrix[col][row].map(Cell.number) ?? .missing
                    }
                } else {
                    let named = token.quoted ? sheet.constants?.filter { $0.value.name?.caseInsensitiveCompare(token.value) == .orderedSame } : nil
                    if let id = try SessionCalculator.constantID(token) ?? named?.first?.key {
                        guard let constant = sheet.resolvedConstant(id) else { throw SigmaError.invalid("На листе нет константы K\(id).") }
                        if named?.isEmpty == false, try named?.count != 1 || find(token, in: sheet) != nil {
                            throw SigmaError.invalid("Укажите номер константы вместо неоднозначного имени.")
                        }
                        let label = constant.name.map { "K\(id) · " + $0 } ?? "K\(id)"
                        try appendTable(title: nil, headers: [label], rowCount: 1) { _, _ in constant.cell }
                    } else {
                        columns.append(try column(token, in: sheet))
                    }
                }
            }
            if !columns.isEmpty {
                try appendTable(title: nil, headers: columns.map(\.name), rowCount: columns.map(\.dataRowCount).max() ?? 0) { row, col in
                    let column = columns[col]
                    guard row < column.dataRowCount else { return .missing }
                    let value = column.values[row]
                    return column.kind == .dateSerial && value != .missing ? .text(column.displayText(for: value)) : value
                }
            }
            report.minitabTables = tables
            report.minitabCommandLines = [command.text]
            report.minitabSourceColumns = columns.map(\.id)
            return ([report], nil)
        case .name:
            guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }), !tokens.isEmpty, tokens.count.isMultiple(of: 2) else {
                throw SigmaError.invalid("Для NAME укажите пары из переменной и имени в кавычках.")
            }
            for index in stride(from: 0, to: tokens.count, by: 2) {
                let variable = tokens[index], label = tokens[index + 1]
                let name = label.value == " " ? "" : label.value
                guard label.quoted, label.value != "", validVariableName(name) else {
                    throw SigmaError.invalid("Недопустимое имя переменной для NAME.")
                }
                let matrix = try matrixNumber(variable, in: sheet)
                let constant = try SessionCalculator.constantID(variable) ?? sheet.constants?.first(where: {
                    variable.quoted && $0.value.name?.caseInsensitiveCompare(variable.value) == .orderedSame
                })?.key
                let target = matrix == nil && constant == nil ? try find(variable, in: sheet) : nil
                if !name.isEmpty {
                    let used = sheet.columns.contains { $0.id != target?.id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
                        || sheet.constants?.contains { $0.key != constant && $0.value.name?.caseInsensitiveCompare(name) == .orderedSame } == true
                        || sheet.matrixIdentities?.contains { $0.key != matrix && $0.value.name.caseInsensitiveCompare(name) == .orderedSame } == true
                    guard !used else { throw SigmaError.invalid("На листе уже есть переменная с именем «\(name)».") }
                }
                if let matrix, sheet.matrices?[matrix] != nil {
                    let uuid = sheet.matrixIdentities?[matrix]?.uuid
                    if sheet.matrixIdentities == nil { sheet.matrixIdentities = [:] }
                    sheet.matrixIdentities?[matrix] = .init(name: name, uuid: uuid)
                } else if let constant, sheet.constants?[constant] != nil {
                    sheet.constants?[constant]?.name = name.isEmpty ? nil : name
                } else if let target {
                    try sheet.renameColumn(id: target.id, name: name.isEmpty ? target.id : name)
                } else {
                    throw SigmaError.invalid("Переменная \(variable.text) отсутствует на листе.")
                }
            }
            return ([], nil)
        case .invert, .eigen:
            let isEigen = verb == .eigen
            guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }),
                  (isEigen ? (2...3) : (2...2)).contains(tokens.count),
                  let source = try matrixNumber(tokens[0], in: sheet) else {
                throw SigmaError.invalid("Формат команды: " + (isEigen ? "EIGEN M1 C1 [M2]." : "INVERT M1 M2."))
            }
            guard let stored = sheet.matrices?[source] else { throw SigmaError.invalid("На листе нет матрицы M\(source).") }
            let n = stored.count
            guard n > 0, stored.allSatisfy({ $0.count == n }) else { throw SigmaError.invalid("Нужна квадратная матрица.") }
            var matrix = MixedMatrix(rows: n, columns: n)
            for (j, column) in stored.enumerated() {
                try cancellation()
                for (i, cell) in column.enumerated() {
                    guard let value = cell, value.isFinite else { throw SigmaError.invalid("В исходной матрице есть пропуски или бесконечные значения.") }
                    if isEigen && i > j && stored[i][j] != value { throw SigmaError.invalid("Для EIGEN нужна симметричная матрица.") }
                    matrix[i, j] = value
                }
            }
            if isEigen {
                let target = tokens.count == 3 ? try matrixNumber(tokens[2], in: sheet) : nil
                guard tokens.count == 2 || target != nil else { throw SigmaError.invalid("Укажите матрицу для собственных векторов.") }
                guard let spectrum = matrix.spectralDecomposition(), spectrum.values.allSatisfy(\.isFinite) else {
                    throw SigmaError.invalid("Не удалось вычислить собственные значения.")
                }
                try cancellation()
                let order = spectrum.values.indices.sorted { abs(spectrum.values[$0]) > abs(spectrum.values[$1]) }
                let output = Column(id: "", name: "Собственные значения", kind: .numeric,
                                    values: order.map { .number(spectrum.values[$0]) }, storedRowCount: n)
                let id = try store([output], in: &sheet, at: tokens[1...1]).last
                if let target {
                    sheet.setMatrix(order.map { j in (0..<n).map { i in spectrum.vectors[i, j] } }, id: target)
                }
                return ([], id)
            }
            guard let target = try matrixNumber(tokens[1], in: sheet) else { throw SigmaError.invalid("Укажите матрицу назначения.") }
            guard let inverse = matrix.solve(MixedMatrix.identity(n).values, rightHandSides: n) else {
                throw SigmaError.invalid("Не удалось обратить матрицу. Она вырождена или результат вне числового диапазона.")
            }
            try cancellation()
            sheet.setMatrix((0..<n).map { j in inverse[(j * n)..<((j + 1) * n)].map(Optional.some) }, id: target)
            return ([], nil)
        case .defineMatrix, .diagonal:
            guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                throw SigmaError.invalid("Команда " + verb.rawValue + " выполняется без подкоманд.")
            }
            if verb == .defineMatrix {
                guard tokens.count == 4, let value = try scalarArgument(tokens[0], sheet: sheet),
                      let rows = try scalarArgument(tokens[1], sheet: sheet).flatMap(Int.init(exactly:)),
                      let count = try scalarArgument(tokens[2], sheet: sheet).flatMap(Int.init(exactly:)),
                      rows > 0, count > 0, rows <= WorkbookReading.maxCells / count,
                      let id = try matrixNumber(tokens[3], in: sheet) else {
                    throw SigmaError.invalid("Для DEFINE укажите значение, число строк, число столбцов и матрицу назначения.")
                }
                sheet.setMatrix(Array(repeating: Array(repeating: value, count: rows), count: count), id: id)
                return ([], nil)
            }
            guard tokens.count == 2 else { throw SigmaError.invalid("Для DIAGONAL укажите столбец и матрицу или матрицу и столбец.") }
            if let source = try matrixNumber(tokens[0], in: sheet), let matrix = sheet.matrices?[source] {
                let count = min(matrix.count, matrix.first?.count ?? 0)
                let values = (0..<count).map { matrix[$0][$0].map(Cell.number) ?? .missing }
                let result = Column(id: "", name: "Диагональ", kind: .numeric, values: values, storedRowCount: count)
                return ([], try store([result], in: &sheet, at: tokens.suffix(1)).last)
            }
            let input = try column(tokens[0], in: sheet)
            let count = input.dataRowCount
            guard let id = try matrixNumber(tokens[1], in: sheet), input.kind == .numeric, count > 0,
                  count <= WorkbookReading.maxCells / count else { throw SigmaError.invalid("Для диагональной матрицы нужен числовой столбец допустимой длины.") }
            let zero = Array<Double?>(repeating: 0, count: count)
            let matrix = try (0..<count).map { i in
                try cancellation()
                var values = zero
                values[i] = input.values[i].number
                return values
            }
            sheet.setMatrix(matrix, id: id)
            return ([], nil)
        case .copy:
            guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
                throw SigmaError.invalid("Копирование матриц выполняется без подкоманд.")
            }
            return ([], try copyMatrix(tokens, in: &sheet))
        case .calculate:
            guard let body = command.main.assignment else {
                throw SigmaError.invalid("Введите присваивание, например LET K1 = MEAN(C1).")
            }
            let assignment = try SessionCalculator.evaluate(body, in: sheet, cancellation: cancellation)
            return ([], try storeCalculation(assignment, in: &sheet))
        case .walsh, .difference, .slope:
            let count = verb == .walsh ? 1 : 2
            try require(verb, tokens.count, allowed: [count + 1, count + 3])
            let first = try column(tokens[0], in: sheet)
            let second = try count == 2 ? column(tokens[1], in: sheet) : nil
            let method: PairwiseTransforms.Method = verb == .walsh ? .averages : (verb == .difference ? .differences : .slopes)
            let output = try PairwiseTransforms.calculate(method, first: first, second: second,
                                                          includeRows: tokens.count == count + 3, cancellation: cancellation)
            return ([], try store(output, in: &sheet, at: tokens.dropFirst(count)).last)
        case .sign, .signInterval, .wilcoxon, .wilcoxonInterval, .runs:
            guard !tokens.isEmpty else { throw SigmaError.invalid("Укажите хотя бы один столбец.") }
            let inputs = try tokens.map { try column($0, in: original) }
            let result = try inputs.map { input in
                try cancellation()
                guard input.kind == .numeric else {
                    throw SigmaError.invalid("Столбец «\(input.name)» должен быть числовым.")
                }
                if verb == .runs {
                    let result = try OneSampleNonparametrics.runs(input.sampleNumbers, cutoff: scalar, cancellation: cancellation)
                    let group = scalar.map { "Порог \($0.formatted())" } ?? "Порог по среднему"
                    return run("Критерий серий", [input.name, group],
                               ["H₀ порядок наблюдений случаен", "H₁ порядок наблюдений отличается от случайного"],
                               median: .runs(result))
                }
                let isSign = verb == .sign || verb == .signInterval
                let interval = verb == .signInterval || verb == .wilcoxonInterval
                let level = confidence(scalar)
                let null = scalar ?? 0
                let mode: OneSampleNonparametrics.MedianMode = interval
                    ? .confidence(level) : .hypothesis(null: null, alternative: alternative)
                let result = try OneSampleNonparametrics.median(input.sampleNumbers, method: isSign ? .sign : .wilcoxon,
                                                               mode: mode, cancellation: cancellation)
                let description = interval ? "Доверие \(level.formatted(.percent))" : "Проверяемая медиана \(null.formatted())"
                let parameters = interval ? [] : ["H₀ η = \(null.formatted())", "H₁ η \(alternative.symbol) \(null.formatted())"]
                let title = isSign ? "Критерий знаков" : "Критерий знаковых рангов Уилкоксона"
                return run(title, [input.name, description], parameters, median: .median(result))
            }
            return (result, nil)
        case .mannWhitney, .kruskalWallis:
            try require(verb, tokens.count, allowed: [2])
            let first = try column(tokens[0], in: sheet)
            let second = try column(tokens[1], in: sheet)
            if verb == .mannWhitney {
                let level = confidence(scalar)
                let result = try RankTests.mannWhitney(first, second, confidence: level,
                                                       alternative: alternative, cancellation: cancellation)
                return ([run("Критерий Манна–Уитни", ["\(first.name) − \(second.name)"],
                             ["H₀ η₁ − η₂ = 0", "H₁ η₁ − η₂ \(alternative.symbol) 0", "Доверие \(level.formatted(.percent))"],
                             ranks: result)], nil)
            }
            let result = try RankTests.kruskalWallis(first, factor: second, cancellation: cancellation)
            return ([run("Критерий Краскела–Уоллиса", [first.name, "Группы по \(second.name)"],
                         ["H₀ все медианы равны", "H₁ хотя бы одна медиана отличается"], ranks: result)], nil)
        case .friedman, .mood:
            let count = verb == .friedman ? 3 : 2
            try require(verb, tokens.count, allowed: [count, count + 1, count + 2])
            let first = try column(tokens[0], in: sheet)
            let second = try column(tokens[1], in: sheet)
            let destinations = tokens.dropFirst(count)
            if verb == .mood {
                let result = try MoodMedianTest.fit(response: first, factor: second, cancellation: cancellation)
                let ids = try storeDiagnostics(result.diagnostics, in: &sheet, at: destinations)
                let revision = ids.contains(first.id) || ids.contains(second.id) ? original.dataRevision : sheet.dataRevision
                var report = run(MoodMedianTest.title, [first.name, second.name], MoodMedianTest.hypotheses,
                                 revision: revision, mood: result)
                report.minitabSourceColumns = [first.id, second.id]
                report.minitabCommandLines = command.text.components(separatedBy: .newlines)
                return ([report], ids.last)
            }
            let block = try column(tokens[2], in: sheet)
            let result = try FriedmanTest.fit(response: first, treatment: second, block: block, cancellation: cancellation)
            let ids = try storeDiagnostics(result.diagnostics, in: &sheet, at: destinations)
            let revision = [first.id, second.id, block.id].contains(where: ids.contains)
                ? original.dataRevision : sheet.dataRevision
            return ([run("Критерий Фридмана", [first.name, "Воздействие \(second.name)", "Блок \(block.name)"],
                         ["H₀ все эффекты воздействий равны нулю", "H₁ хотя бы один эффект отличается от нуля"],
                         revision: revision, friedman: result)], ids.last)
        }
    }

    private static func twoPoissonRates(_ command: Command, arguments: [Token], sheet: Worksheet,
                                        cancellation: () throws -> Void) throws -> AnalysisRun {
        var options = TwoPoissonRates.Options()
        var frequencies: [Column] = []
        var stacked = false
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let key = String(clause.verb.prefix(4))
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для TWORATE.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            func scalar(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                return value
            }
            switch clause.verb {
            case "LENG", "LENGTH":
                guard (1...2).contains(args.count) else { throw error }
                options.lengths = try args.map(scalar)
            case "FREQ", "FREQUENCY":
                guard !args.isEmpty else { throw error }
                frequencies = try expandColumns(args).map { try column($0, in: sheet) }
            case "CONF", "CONFIDENCE", "ALTE", "ALTERNATIVE", "TEST":
                guard args.count == 1 else { throw error }
                let value = try scalar(args[0])
                switch key {
                case "CONF": options.confidence = value / 100
                case "TEST": options.difference = value
                default:
                    guard [-1, 0, 1].contains(value) else { throw error }
                    options.alternative = value == 0 ? .twoSided : (value < 0 ? .less : .greater)
                }
            case "STAC", "STACKED":
                guard args.isEmpty else { throw error }
                stacked = true
            case "POOL", "POOLED":
                guard args.isEmpty else { throw error }
                options.pooled = true
            default: throw error
            }
        }
        let args = try expandColumns(arguments)
        let first: OnePoissonRate.Sample
        let second: OnePoissonRate.Sample
        let ids: [String]
        switch args.count {
        case 2:
            let firstColumn = try column(args[0], in: sheet)
            let secondColumn = try column(args[1], in: sheet)
            guard firstColumn.id != secondColumn.id else { throw SigmaError.invalid("Укажите два разных столбца.") }
            guard frequencies.isEmpty || frequencies.count == (stacked ? 1 : 2) else {
                throw SigmaError.invalid("Укажите по одному столбцу частот для каждого столбца подсчётов.")
            }
            if stacked {
                let observed = Set(zip(firstColumn.values, secondColumn.values).compactMap { count, level in
                    count != .missing && level != .missing ? level : nil
                })
                let order = (secondColumn.levelOrder ?? []).filter(observed.contains)
                let levels = order + observed.subtracting(order).sorted(by: Cell.levelPrecedes)
                guard levels.count == 2 else { throw SigmaError.invalid("Укажите столбец с двумя группами для TWORATE.") }
                first = try .init(firstColumn, frequency: frequencies.first, group: (secondColumn, levels[0]), cancellation: cancellation)
                second = try .init(firstColumn, frequency: frequencies.first, group: (secondColumn, levels[1]), cancellation: cancellation)
            } else {
                first = try .init(firstColumn, frequency: frequencies.first, cancellation: cancellation)
                second = try .init(secondColumn, frequency: frequencies.last, cancellation: cancellation)
            }
            ids = [firstColumn.id, secondColumn.id] + frequencies.map(\.id)
        case 4 where !stacked && frequencies.isEmpty:
            let counts = try args.map { try seriesInteger($0, sheet: sheet) }
            first = try .init(label: "Выборка 1", count: counts[0], events: counts[1])
            second = try .init(label: "Выборка 2", count: counts[2], events: counts[3])
            ids = []
        default:
            throw SigmaError.invalid("Для TWORATE укажите два столбца или объём и число событий для каждой из двух выборок.")
        }
        return try TwoPoissonRates.report(first, second, options: options, sheet: sheet, columns: ids,
                                          command: command.text.components(separatedBy: .newlines))
    }

    private static func onePoissonRate(_ command: Command, arguments: [Token], sheet: Worksheet,
                                       cancellation: () throws -> Void) throws -> AnalysisRun {
        var options = OnePoissonRate.Options()
        var lengths = [1.0]
        var frequencies: [Column] = []
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let key = String(clause.verb.prefix(4))
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для ONERATE.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            func scalar(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                return value
            }
            switch clause.verb {
            case "FREQ", "FREQUENCY":
                guard !args.isEmpty else { throw error }
                frequencies = try expandColumns(args).map { try column($0, in: sheet) }
            case "LENG", "LENGTH":
                guard !args.isEmpty else { throw error }
                lengths = try args.map(scalar)
            case "CONF", "CONFIDENCE", "ALTE", "ALTERNATIVE", "TEST":
                guard args.count == 1 else { throw error }
                let value = try scalar(args[0])
                switch key {
                case "CONF": options.confidence = value / 100
                case "TEST": options.hypothesis = value
                default:
                    guard [-1, 0, 1].contains(value) else { throw error }
                    options.alternative = value == 0 ? .twoSided : (value < 0 ? .less : .greater)
                }
            case "USEZ":
                guard args.isEmpty else { throw error }
                options.normalApproximation = true
            default: throw error
            }
        }
        guard let first = arguments.first else {
            throw SigmaError.invalid("Для ONERATE укажите столбцы подсчётов или объём выборки и число событий.")
        }
        let samples: [OnePoissonRate.Sample]
        let ids: [String]
        if try scalarArgument(first, sheet: sheet) != nil {
            guard arguments.count >= 2, frequencies.isEmpty else {
                throw SigmaError.invalid("После объёма выборки укажите число событий для каждой выборки.")
            }
            let count = try seriesInteger(first, sheet: sheet)
            samples = try arguments.dropFirst().enumerated().map { index, token in
                try OnePoissonRate.Sample(label: "Выборка \(index + 1)", count: count, events: seriesInteger(token, sheet: sheet))
            }
            ids = []
        } else {
            let columns = try expandColumns(arguments).map { try column($0, in: sheet) }
            guard frequencies.isEmpty || frequencies.count == columns.count else {
                throw SigmaError.invalid("Укажите по одному столбцу частот для каждого столбца подсчётов.")
            }
            samples = try columns.enumerated().map { index, column in
                try OnePoissonRate.Sample(column, frequency: frequencies.isEmpty ? nil : frequencies[index], cancellation: cancellation)
            }
            ids = columns.map(\.id) + frequencies.map(\.id)
        }
        return try OnePoissonRate.report(samples, lengths: lengths, options: options, sheet: sheet, columns: ids,
                                         command: command.text.components(separatedBy: .newlines), cancellation: cancellation)
    }

    private static func twoVariances(_ command: Command, arguments: [Token], sheet: Worksheet,
                                     cancellation: () throws -> Void) throws -> AnalysisRun {
        var options = TwoVariances.Options()
        var hypothesis: OneVariance.Hypothesis?
        var stacked = false
        var stdev = false
        var noDefault = false
        var labels: [String]?
        var tables = Set<TwoVariances.Table>()
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let key = String(clause.verb.prefix(4))
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для TWOVARIANCES.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            if let table = TwoVariances.Table.allCases.first(where: { $0.rawValue == clause.verb || $0.rawValue.prefix(4) == clause.verb }) {
                guard args.isEmpty else { throw error }
                tables.insert(table)
                continue
            }
            if let plot = TwoVariances.Plot.allCases.first(where: { $0.rawValue == clause.verb || $0.rawValue.prefix(4) == clause.verb }) {
                guard args.isEmpty else { throw error }
                options.plots.insert(plot)
                continue
            }
            switch clause.verb {
            case "CONF", "CONFIDENCE", "ALTE", "ALTERNATIVE", "STES", "STEST", "VTES", "VTEST":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                switch key {
                case "CONF": options.confidence = value / 100
                case "ALTE":
                    guard [-1, 0, 1].contains(value) else { throw error }
                    options.alternative = value == 0 ? .twoSided : (value < 0 ? .less : .greater)
                default:
                    guard hypothesis == nil else { throw error }
                    hypothesis = .init(value: value, usesStandardDeviation: key == "STES")
                }
            case "STAC", "STACKED", "STDE", "STDEV", "USEF", "NODE", "NODEFAULT":
                guard args.isEmpty else { throw error }
                switch key {
                case "STAC": stacked = true
                case "STDE": stdev = true
                case "USEF": options.useF = true
                default: noDefault = true
                }
            case "SNAM", "SNAMES":
                guard args.count == 2, args.allSatisfy({ $0.quoted && !$0.value.isEmpty }) else { throw error }
                labels = args.map(\.value)
            default: throw error
            }
        }
        options.standardDeviation = stdev || hypothesis?.usesStandardDeviation == true
        options.hypothesis = hypothesis ?? .init(value: 1, usesStandardDeviation: options.standardDeviation)
        if noDefault { options.tables = tables }
        let args = try expandColumns(arguments)
        let samples: [OneVariance.Sample]
        let ids: [String]
        var valueAxis = "Значение"
        switch args.count {
        case 2 where labels == nil:
            let first = try column(args[0], in: sheet)
            let second = try column(args[1], in: sheet)
            guard first.id != second.id, first.kind == .numeric, stacked || second.kind == .numeric else {
                throw SigmaError.invalid("Укажите два числовых столбца или числовой столбец и группы для TWOVARIANCES.")
            }
            if stacked {
                valueAxis = first.name
                var groups: [Cell: [Double]] = [:]
                for (index, pair) in zip(first.numbers, second.values).enumerated() {
                    if index.isMultiple(of: 1024) { try cancellation() }
                    let (value, group) = pair
                    if let value, group != .missing, group != .text("") {
                        groups[group, default: []].append(value)
                    }
                }
                guard groups.count == 2 else { throw SigmaError.invalid("Столбец групп должен содержать две группы.") }
                let levels = groups.keys.sorted(by: Cell.levelPrecedes)
                let firstLevel = second.levelOrder?.first { groups[$0] != nil } ?? levels[0]
                let secondLevel = firstLevel == levels[0] ? levels[1] : levels[0]
                samples = try [firstLevel, secondLevel].map { level in
                    let values = try Statistics.observations(groups[level, default: []].map(Optional.some))
                    let variance = try Statistics.sampleVariance(values, center: Statistics.center(values))
                    return .init(label: level.text, count: values.count, variance: variance, observations: values)
                }
            } else {
                samples = try [OneVariance.Sample(first), OneVariance.Sample(second)]
            }
            ids = [first.id, second.id]
        case 4 where !stacked:
            samples = try [0, 2].map { offset in
                let n = try seriesInteger(args[offset], sheet: sheet)
                guard let spread = try scalarArgument(args[offset + 1], sheet: sheet), spread > 0 else {
                    throw SigmaError.invalid("Укажите положительный выборочный разброс.")
                }
                return .init(label: labels?[offset / 2] ?? "Выборка \(offset / 2 + 1)", count: n,
                             variance: stdev ? spread * spread : spread)
            }
            ids = []
        default:
            throw SigmaError.invalid("Для TWOVARIANCES укажите два столбца или объём и разброс каждой выборки.")
        }
        try cancellation()
        return try TwoVariances.report(samples[0], samples[1], options: options, sheet: sheet, columns: ids, valueAxis: valueAxis,
                                       command: command.text.components(separatedBy: .newlines))
    }

    private static func equalVariances(_ command: Command, arguments: [Token], sheet: inout Worksheet,
                                       cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        var options = EqualVariances.Options()
        var unstacked = false, noDefault = false
        var tables = Set<EqualVariances.Table>()
        var targets: [(EqualVariances.Storage, [Token])] = []
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let key = String(clause.verb.prefix(4))
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для VARTEST.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            if let table = EqualVariances.Table.allCases.first(where: { $0.rawValue == clause.verb || $0.rawValue.prefix(4) == clause.verb }) {
                guard args.isEmpty else { throw error }
                tables.insert(table)
            } else if let plot = EqualVariances.Plot.allCases.first(where: { $0.rawValue == clause.verb || $0.rawValue.prefix(4) == clause.verb }) {
                guard args.isEmpty else { throw error }
                options.plots.insert(plot)
            } else if let output = EqualVariances.Storage.allCases.first(where: { $0.rawValue == clause.verb || $0.rawValue.prefix(4) == clause.verb }) {
                let columns = try expandColumns(args)
                guard columns.count == output.columns else { throw error }
                targets.append((output, columns))
            } else {
                switch clause.verb {
                case "CONF", "CONFIDENCE":
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                    options.confidence = value / 100
                case "UNST", "UNSTACKED", "USEB", "USEBARTLETT", "NODE", "NODEFAULT":
                    guard args.isEmpty else { throw error }
                    switch key {
                    case "UNST": unstacked = true
                    case "USEB": options.normal = true
                    default: noDefault = true
                    }
                default: throw error
                }
            }
        }
        if noDefault { options.tables = tables }
        let columns = try expandColumns(arguments).map { try column($0, in: sheet) }
        guard columns.count >= 2, Set(columns.map(\.id)).count == columns.count,
              columns[0].kind == .numeric, !unstacked || columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Укажите числовой отклик и столбцы факторов либо отдельные числовые столбцы выборок.")
        }
        let samples: [OneVariance.Sample]
        let levels: [[Cell]]
        let factors: [String]
        if unstacked {
            samples = try columns.map { try OneVariance.Sample($0) }
            levels = columns.map { [.text($0.name)] }
            factors = ["Выборка"]
        } else {
            let grouping = Array(columns.dropFirst())
            let rows = grouping.map(\.values)
            let order = grouping.map { column in
                Dictionary((column.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
            }
            var grouped: [[Cell]: [Double]] = [:]
            for (row, value) in columns[0].numbers.enumerated() {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard let value else { continue }
                let key = rows.map { $0.indices.contains(row) ? $0[row] : .missing }
                if key.allSatisfy({ $0 != .missing && $0 != .text("") }) { grouped[key, default: []].append(value) }
            }
            levels = grouped.keys.sorted { a, b in
                guard let i = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
                let x = order[i][a[i]] ?? Int.max, y = order[i][b[i]] ?? Int.max
                return x == y ? Cell.levelPrecedes(a[i], b[i]) : x < y
            }
            factors = grouping.map(\.name)
            samples = try levels.map { key in
                let values = grouped[key, default: []]
                let variance = try Statistics.sampleVariance(values, center: Statistics.center(values))
                return .init(label: key.map(\.text).joined(separator: " · "), count: values.count,
                             variance: variance, observations: values)
            }
        }
        let result = try EqualVariances.fit(samples, levels: levels, factors: factors,
                                            axis: unstacked ? "Значение" : columns[0].name, sheet: sheet,
                                            columns: columns.map(\.id), command: command.text.components(separatedBy: .newlines),
                                            options: options, cancellation: cancellation)
        let output = try targets.flatMap { kind, _ -> [Column] in
            guard let values = result.stored[kind] else {
                throw SigmaError.invalid("В выбранном режиме результат \(kind.rawValue) недоступен.")
            }
            return values
        }
        guard let length = output.map({ $0.values.count }).max() else { return ([result.run], nil) }
        let padded = output.map { column in
            Column(id: column.id, name: column.name, kind: .numeric,
                   values: column.values + Array(repeating: .missing, count: length - column.values.count),
                   storedRowCount: column.values.count)
        }
        let ids = try store(padded, in: &sheet, at: targets.flatMap(\.1)[...])
        return ([result.run], ids.last)
    }

    private static func stem(_ command: Command, arguments: [Token], sheet: Worksheet,
                             cancellation: () throws -> Void) throws -> AnalysisRun {
        let columns = try expandColumns(arguments).map { try column($0, in: sheet) }
        guard !columns.isEmpty, columns.allSatisfy({ $0.kind != .text }) else {
            throw SigmaError.invalid("Для STEM укажите числовые столбцы или даты.")
        }
        var by: Column?, increment: Double?, trim = false
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду " + clause.verb + " для STEM.")
            switch clause.verb {
            case "BY":
                guard args.count == 1, by == nil, !trim else { throw error }
                by = try column(args[0], in: sheet)
                guard by?.kind != .text else { throw error }
            case "TRIM":
                guard args.isEmpty, by == nil, !trim else { throw error }
                trim = true
            case "INCREMENT", "INCR":
                guard args.count == 1, increment == nil, let value = try scalarArgument(args[0], sheet: sheet),
                      value > 0, value.isFinite else { throw error }
                increment = value
            default: throw error
            }
        }
        var run = AnalysisRun(title: StemAndLeaf.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name), parameters: [], metrics: [])
        run.minitabTables = try columns.flatMap {
            try StemAndLeaf.tables(column: $0, by: by, trim: trim, increment: increment, cancellation: cancellation)
        }
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        run.minitabSourceColumns = columns.map(\.id) + (by.map { [$0.id] } ?? [])
        return run
    }

    private static func empiricalCDF(_ command: Command, arguments: [Token], sheet: Worksheet,
                                     cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let input = try expandColumns(arguments).map { try column($0, in: sheet) }
        guard !input.isEmpty, input.allSatisfy({ $0.kind == .numeric }), Set(input.map(\.id)).count == input.count else {
            throw SigmaError.invalid("Для ECDF выберите разные числовые столбцы.")
        }
        var groups: [Column] = []
        var frequency: Column?
        var scale: EmpiricalCDF.Scale?
        var family: EmpiricalCDF.Fit?
        var parameters: [Double]?
        var hasFit = false, overlay = false, omitMissing = false
        var customTitle: String?
        var referenceRequests: [EmpiricalCDF.ReferenceRequest] = []
        var referenceIndex: Int?
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ECDF.")
            let tokens = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted else { throw invalid }
            if !["PTILES", "DVALUE", "PSHOW"].contains(clause.verb) {
                guard seen.insert(clause.verb).inserted else { throw invalid }
                referenceIndex = nil
            }
            switch clause.verb {
            case "PTILES":
                let values = try tokens.compactMap { try scalarArgument($0, sheet: sheet) }
                guard !values.isEmpty, values.count == tokens.count else { throw invalid }
                referenceIndex = referenceRequests.count
                referenceRequests.append(.init(values: values))
            case "DVALUE":
                guard tokens.isEmpty, let index = referenceIndex, !referenceRequests[index].dataValues else { throw invalid }
                referenceRequests[index].dataValues = true
            case "PSHOW":
                guard tokens.count == 1, let index = referenceIndex,
                      let option = try scalarArgument(tokens[0], sheet: sheet), let raw = Int(exactly: option),
                      let labels = EmpiricalCDF.ReferenceLabels(rawValue: raw) else { throw invalid }
                referenceRequests[index].labels = labels
            case "PERCENT", "PROBABILITY":
                guard tokens.isEmpty, scale == nil else { throw invalid }
                scale = EmpiricalCDF.Scale(rawValue: clause.verb)
            case "DISTRIBUTION", "CONNECT":
                let selected = try expandColumns(tokens).map { try column($0, in: sheet) }
                guard selected.count <= 3, Set(selected.map(\.id)).count == selected.count,
                      groups.isEmpty || selected.isEmpty || selected.map(\.id) == groups.map(\.id) else { throw invalid }
                if !selected.isEmpty { groups = selected }
                if clause.verb == "DISTRIBUTION" { hasFit = true }
            case "NORMAL":
                guard tokens.isEmpty, family == nil else { throw invalid }
                family = .normal
            case "HPARAMETERS":
                parameters = try tokens.compactMap { try scalarArgument($0, sheet: sheet) }
                guard parameters?.count == tokens.count, !tokens.isEmpty else { throw invalid }
            case "FREQUENCY":
                guard tokens.count == 1 else { throw invalid }
                let col = try column(tokens[0], in: sheet)
                guard col.kind == .numeric else { throw invalid }
                frequency = col
            case "OVERLAY", "NOMISS":
                guard tokens.isEmpty else { throw invalid }
                if clause.verb == "OVERLAY" { overlay = true } else { omitMissing = true }
            case "TITLE":
                guard tokens.count == 1, tokens[0].quoted, !tokens[0].value.isEmpty else { throw invalid }
                customTitle = tokens[0].value
            default:
                guard let fit = CapabilityDistribution(rawValue: clause.verb), tokens.isEmpty, family == nil else { throw invalid }
                family = .other(fit)
            }
        }
        guard hasFit || (family == nil && parameters == nil) else {
            throw SigmaError.invalid("Укажите DISTRIBUTION перед настройками распределения ECDF.")
        }
        guard referenceRequests.isEmpty || (hasFit
              && referenceRequests.reduce(0, { $0 + $1.values.count }) <= 50
              && referenceRequests.allSatisfy({ $0.dataValues || $0.values.allSatisfy { $0 > 0 && $0 < 100 } })) else {
            throw SigmaError.invalid("Для PTILES укажите подгонку и до 50 отметок. Процентили задаются между 0 и 100.")
        }
        if let parameters {
            switch family ?? .normal {
            case .normal:
                guard parameters.count == 2, parameters[1] > 0 else {
                    throw SigmaError.invalid("Для нормальной кривой укажите среднее и положительное стандартное отклонение.")
                }
            case .other:
                break
            }
        }
        return try (overlay ? [input] : input.map { [$0] }).map { columns in
            var run = AnalysisRun(title: customTitle ?? "Эмпирическая функция распределения", worksheet: sheet.name,
                                  worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name), metrics: [])
            run.minitabTables = try EmpiricalCDF.tables(columns: columns, groups: groups, frequency: frequency,
                                                        scale: scale ?? .percent, fit: hasFit ? family ?? .normal : nil,
                                                        parameters: parameters, omitMissing: omitMissing,
                                                        referenceRequests: referenceRequests, cancellation: cancellation)
            run.minitabCommandLines = command.text.components(separatedBy: .newlines)
            run.minitabSourceColumns = (columns + groups + (frequency.map { [$0] } ?? [])).map(\.id)
            return run
        }
    }

    private struct DistributionPlotInput {
        var family: ContinuousDistribution?
        var parameters: [Double] = []
        var columns: [Column] = []
        var countTrials: Bool?
        var region: ProbabilityDistributionPlot.Region?
        var byX: Bool?
        var boundaries: [Double] = []

        func tables(cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
            guard let family else { throw SigmaError.invalid("После DISTRIBUTION укажите распределение и его параметры.") }
            var shade: ProbabilityDistributionPlot.Shade?
            if let region {
                guard boundaries.count == (region == .middle ? 2 : 1),
                      (byX == true || boundaries.allSatisfy({ $0 > 0 && $0 < 1 })),
                      (region != .middle || boundaries[0] <= boundaries[1]) else {
                    throw SigmaError.invalid("Проверьте границы области. Вероятности задаются числами между 0 и 1.")
                }
                shade = .init(region: region, byX: byX ?? false, values: boundaries)
            }
            let first = parameters.first ?? family.defaults.first
            let second = parameters.dropFirst().first ?? family.defaults.second
            let third = parameters.dropFirst(2).first ?? 0
            try family.validate(first: first, second: second, third: third)
            let table = try family == .discrete
                ? DiscreteProbabilityTable(values: columns[0], probabilities: columns[1], cancellation: cancellation) : nil
            let details = table == nil ? parameters.map { String($0) } : columns.map(\.name)
            let trials = family.hasTrialCountMode && (countTrials ?? true)
            let label = family.title + " (" + details.joined(separator: ", ") + ")"
                + (family.hasTrialCountMode ? (trials ? " · испытания" : " · неудачи") : "")
            let distribution = ProbabilityDistributionPlot.Distribution(kind: family, first: first, second: second, third: third,
                                                                          table: table, countTrials: trials, label: label)
            return try distribution.tables(shade: shade, cancellation: cancellation)
        }
    }

    private static func distributionPlot(_ command: Command, arguments: [Token], sheet: Worksheet,
                                         cancellation: () throws -> Void) throws -> [AnalysisRun] {
        guard arguments.isEmpty else { throw SigmaError.invalid("Параметры DPLOT задаются подкомандами.") }
        var inputs: [DistributionPlotInput] = []
        var title: String?
        var overlay: Bool?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для DPLOT.")
            let tokens = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted else { throw invalid }
            if clause.verb == "DISTRIBUTION" {
                guard tokens.isEmpty else { throw invalid }
                inputs.append(.init())
                continue
            }
            if clause.verb == "TITLE" {
                guard title == nil, tokens.count == 1, tokens[0].quoted, !tokens[0].value.isEmpty else { throw invalid }
                title = tokens[0].value
                continue
            }
            if ["OVERLAY", "SEPARATE"].contains(clause.verb) {
                guard overlay == nil, tokens.isEmpty else { throw invalid }
                overlay = clause.verb == "OVERLAY"
                continue
            }
            guard let index = inputs.indices.last else { throw invalid }
            func numbers() throws -> [Double] {
                try tokens.map {
                    guard let value = try scalarArgument($0, sheet: sheet), value.isFinite else { throw invalid }
                    return value
                }
            }
            switch clause.verb {
            case "SHADE":
                let values = try numbers()
                guard inputs[index].family != nil, inputs[index].region == nil,
                      values.count == 1, let code = Int(exactly: values[0]), let region = ProbabilityDistributionPlot.Region(rawValue: code) else { throw invalid }
                inputs[index].region = region
            case "SHTYPE":
                let values = try numbers()
                guard inputs[index].region != nil, inputs[index].byX == nil,
                      values.count == 1, values[0] == 1 || values[0] == 2 else { throw invalid }
                inputs[index].byX = values[0] == 2
            case "SHVALUE":
                guard let region = inputs[index].region, inputs[index].boundaries.isEmpty,
                      tokens.count == (region == .middle ? 2 : 1) else { throw invalid }
                inputs[index].boundaries = try numbers()
            case "TOTAL", "NONEVENT":
                guard inputs[index].family?.hasTrialCountMode == true, inputs[index].countTrials == nil, tokens.isEmpty else { throw invalid }
                inputs[index].countTrials = clause.verb == "TOTAL"
            default:
                guard inputs[index].family == nil, let family = ContinuousDistribution(rawValue: clause.verb) else { throw invalid }
                inputs[index].family = family
                switch family {
                case .discrete:
                    guard tokens.count == 2 else { throw invalid }
                    inputs[index].columns = try tokens.map { try column($0, in: sheet) }
                default:
                    guard family.dplotParameterCount.contains(tokens.count) else { throw invalid }
                    inputs[index].parameters = try numbers()
                }
            }
        }
        guard !inputs.isEmpty else { throw SigmaError.invalid("Для DPLOT добавьте хотя бы одну подкоманду DISTRIBUTION.") }
        return try (overlay == false ? inputs.map { [$0] } : [inputs]).map { group in
            let tables = try group.flatMap { try $0.tables(cancellation: cancellation) }
            guard tables.reduce(0, { $0 + $1.rows.count * $1.headers.count }) <= WorkbookReading.maxCells,
                  ProbabilityDistributionPlot(tables: tables) != nil else { throw Statistics.rangeError }
            let columns = group.flatMap(\.columns)
            var run = AnalysisRun(title: title ?? ProbabilityDistributionPlot.title, worksheet: sheet.name,
                                  worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name), metrics: [])
            run.minitabTables = tables
            run.minitabCommandLines = command.text.components(separatedBy: .newlines)
            run.minitabSourceColumns = columns.map(\.id)
            return run
        }
    }

    private static func pieCharts(_ command: Command, arguments: [Token], sheet: Worksheet,
                                  cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let badInput = SigmaError.invalid("Для PIECHART укажите категории или пары вида Значение * Категория.")
        var blocks: [[Token]] = [[]]
        for token in arguments {
            if token.value == "*", !token.quoted { blocks.append([]) }
            else { blocks[blocks.count - 1].append(token) }
        }
        guard blocks.allSatisfy({ !$0.isEmpty }) else { throw badInput }
        typealias Input = (category: Column, summary: Column?)
        var inputs: [Input] = []
        if blocks.count == 1 {
            inputs = try expandColumns(blocks[0]).map { (try column($0, in: sheet), nil) }
        } else {
            for index in 0..<(blocks.count - 1) {
                let summaries = index == 0 ? blocks[0] : Array(blocks[index].suffix(1))
                let categories = index == blocks.count - 2 ? blocks[index + 1] : Array(blocks[index + 1].dropLast())
                guard !categories.isEmpty else { throw badInput }
                let groups = try expandColumns(categories).map { try column($0, in: sheet) }
                for value in try expandColumns(summaries) {
                    let summary = try column(value, in: sheet)
                    inputs += groups.map { ($0, summary) }
                    guard inputs.count <= 64 else { throw Statistics.rangeError }
                }
            }
        }
        guard (1...64).contains(inputs.count) else { throw badInput }
        var options = PieChart.Options()
        var groups: [Column] = [], frequencies: [Column] = []
        var title: String?
        var selection: (excluded: Bool, clause: SessionSyntax.Line)?
        var pending: Bool?
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let tokens = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для PIECHART.")
            guard !clause.tokens[0].quoted, used.insert(clause.verb).inserted else { throw invalid }
            guard pending == nil || ["ROWS", "WHERE"].contains(clause.verb) else { throw invalid }
            switch clause.verb {
            case "PANEL", "SEPARATE":
                guard !(used.contains("PANEL") && used.contains("SEPARATE")) else { throw invalid }
                groups = try expandColumns(tokens).map { try column($0, in: sheet) }
                guard groups.count <= 3, Set(groups.map(\.id)).count == groups.count else { throw invalid }
                options.separate = clause.verb == "SEPARATE"
            case "FREQUENCY":
                frequencies = try expandColumns(tokens).map { try column($0, in: sheet) }
                guard frequencies.count == inputs.count else { throw invalid }
            case "DONUT", "SEMICIRCLE":
                guard tokens.isEmpty, options.style == .pie else { throw invalid }
                options.style = clause.verb == "DONUT" ? .donut : .semicircle
            case "INCREASING", "DECREASING":
                guard tokens.isEmpty, options.order == .original else { throw invalid }
                options.order = clause.verb == "INCREASING" ? .increasing : .decreasing
            case "COMBINE", "DIAMETER", "START", "MARGIN":
                guard tokens.count == 1, let parameter = try scalarArgument(tokens[0], sheet: sheet), parameter.isFinite else { throw invalid }
                switch clause.verb {
                case "COMBINE": options.combine = parameter
                case "DIAMETER": options.diameter = parameter
                case "START": options.angle = parameter.truncatingRemainder(dividingBy: 360)
                default:
                    guard used.contains("PANEL"), (0...0.25).contains(parameter) else { throw invalid }
                    options.margin = parameter
                }
            case "RC":
                guard tokens.count == 2, used.contains("PANEL") else { throw invalid }
                let sizes = try tokens.map { try seriesInteger($0, sheet: sheet) }
                guard sizes.allSatisfy({ (1...64).contains($0) }) else { throw invalid }
                options.columns = sizes[1]
            case "SLABEL", "PCATEGORY", "PFREQUENCY", "PERCENT":
                guard tokens.isEmpty, used.contains("SLABEL") else { throw invalid }
                if clause.verb == "PCATEGORY" { options.labels.insert(.category) }
                if clause.verb == "PFREQUENCY" { options.labels.insert(.amount) }
                if clause.verb == "PERCENT" { options.labels.insert(.percent) }
            case "NOLEGEND", "LEGEND", "NOMISS", "NOEMPTY":
                guard tokens.isEmpty, !(used.contains("NOLEGEND") && used.contains("LEGEND")) else { throw invalid }
                if clause.verb == "NOLEGEND" { options.legend = false }
                if clause.verb == "NOMISS" { options.omitMissing = true }
            case "TITLE":
                guard tokens.count == 1, tokens[0].quoted, !tokens[0].value.isEmpty else { throw invalid }
                title = tokens[0].value
            case "INCLUDE", "EXCLUDE":
                guard tokens.isEmpty, selection == nil else { throw invalid }
                pending = clause.verb == "EXCLUDE"
            case "ROWS", "WHERE":
                guard let excluded = pending, !tokens.isEmpty else { throw invalid }
                selection = (excluded, clause)
                pending = nil
            default: throw invalid
            }
        }
        guard pending == nil else { throw SigmaError.invalid("После INCLUDE или EXCLUDE задайте ROWS или WHERE.") }
        if used.contains("SLABEL"), options.labels.isEmpty { options.labels = .category }
        return try inputs.enumerated().flatMap { index, input -> [AnalysisRun] in
            let frequency = frequencies.indices.contains(index) ? frequencies[index] : nil
            let length = input.category.dataRowCount
            let rows: Set<Int>?
            if let selection {
                let clause = selection.clause
                let tokens = Array(clause.tokens.dropFirst())
                let invalid = AtLine(number: clause.number, detail: "Проверьте фильтр строк для PIECHART.")
                if clause.verb == "WHERE" {
                    guard tokens.count == 1, tokens[0].quoted else { throw invalid }
                    let result = try SessionCalculator.evaluateFormula(tokens[0].value, in: sheet, cancellation: cancellation)
                    guard result.kind == .numeric else { throw invalid }
                    rows = Set((0..<length).compactMap { (result.element(at: $0).number ?? 0) != 0 ? $0 + 1 : nil })
                } else {
                    rows = try plotRows(tokens, length: length, in: sheet, invalid: invalid)
                }
            } else { rows = nil }
            let tables = try PieChart.tables(categories: input.category, summary: input.summary, grouping: groups,
                                             frequency: frequency, includedRows: rows, exclude: selection?.excluded ?? false,
                                             options: options, cancellation: cancellation)
            return tables.map { table in
                let suffix = options.separate ? PieChart(table: table)?.panels.first?.name : nil
                let title = title ?? ["Круговая диаграмма", input.category.name, suffix].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                let sources = [input.category] + [input.summary, frequency].compactMap { $0 } + groups
                var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                      worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), metrics: [])
                run.minitabTables = [table]
                run.minitabSourceColumns = sources.map(\.id)
                run.minitabCommandLines = command.text.components(separatedBy: .newlines)
                return run
            }
        }
    }

    private static func xyPlots(_ command: Command, verb: Verb, arguments: [Token], sheet: Worksheet,
                                cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let invalid = SigmaError.invalid("Запишите \(verb.rawValue) Столбец_Y * Столбец_X.")
        if verb == .marginalPlot || verb == .bubblePlot {
            guard arguments.count == 3, arguments[1].value == "*", !arguments[1].quoted else { throw invalid }
            return [try xyPlot(command, verb: verb, y: column(arguments[0], in: sheet),
                               x: column(arguments[2], in: sheet), sheet: sheet, cancellation: cancellation)]
        }
        var reports: [AnalysisRun] = []
        var remaining = WorkbookReading.maxCells
        try forEachXYPair(arguments, sheet: sheet, invalid: invalid) { x, y in
            try cancellation()
            let report = try xyPlot(command, verb: verb, y: y, x: x, sheet: sheet, cancellation: cancellation)
            remaining -= (report.minitabTables ?? []).reduce(0) { $0 + $1.headers.count * $1.rows.count }
            guard remaining >= 0 else { throw Statistics.rangeError }
            reports.append(report)
        }
        return reports
    }

    private static func forEachXYPair(_ arguments: [Token], sheet: Worksheet, invalid: SigmaError,
                                      body: (Column, Column) throws -> Void) throws {
        let groups = try arguments.split(omittingEmptySubsequences: false, whereSeparator: { !$0.quoted && $0.value == "*" })
            .map(columnBlocks)
        guard groups.count >= 2, groups.first?.count == 1, groups.last?.count == 1,
              groups.dropFirst().dropLast().allSatisfy({ $0.count == 2 }) else { throw invalid }
        for (left, right) in zip(groups, groups.dropFirst()) {
            let ys = try left[left.count - 1].map { try column($0, in: sheet) }
            let xs = try right[0].map { try column($0, in: sheet) }
            for y in ys {
                for x in xs { try body(x, y) }
            }
        }
    }

    private static func binnedScatterPlots(_ command: Command, arguments: [Token], sheet: Worksheet,
                                           cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let clauses = command.subcommands.filter { !$0.tokens.isEmpty }
        if clauses.isEmpty {
            return try xyPlots(command, verb: .scatterPlot, arguments: arguments, sheet: sheet, cancellation: cancellation)
        }
        let invalid = SigmaError.invalid("Запишите NPLOT Столбец_Y * Столбец_X и добавьте BINNED.")
        var pairs: [(x: Column, y: Column)] = []
        var remaining = WorkbookReading.maxCells
        try forEachXYPair(arguments, sheet: sheet, invalid: invalid) { x, y in
            try cancellation()
            remaining -= max(1, x.values.count, x.storedRowCount ?? 0)
            guard remaining >= 0 else { throw Statistics.rangeError }
            pairs.append((x: x, y: y))
        }
        var options = BinnedScatterPlot.Options()
        let keys = ["BINNED", "MEAN", "SCALE", "LOGSK", "MULTIPLE", "INDEPENDENT", "GRADIENT", "DIVERGING", "SEQUENTIAL", "SAME"]
        var seen = Set<String>(), axis: Int?
        for clause in clauses {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для NPLOT.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || String($0.prefix(4)) == clause.verb }),
                  ["SCALE", "LOGSK"].contains(key) || seen.insert(key).inserted else { throw error }
            switch key {
            case "MEAN":
                guard args.count == 1 else { throw error }
                let column = try column(args[0], in: sheet)
                guard column.kind == .numeric else { throw error }
                options.mean = column
            case "SCALE":
                guard args.count == 1 else { throw error }
                let chosen = try seriesInteger(args[0], sheet: sheet)
                guard (1...2).contains(chosen) else { throw error }
                axis = chosen
            case "LOGSK":
                guard let chosen = axis, options.log[chosen] == nil, args.count == 1,
                      let base = try scalarArgument(args[0], sheet: sheet), (2...10).contains(base) else { throw error }
                options.log[chosen] = base
                axis = nil
            case "MULTIPLE":
                options.groups = try expandColumns(args).map { try column($0, in: sheet) }
                guard !options.groups.isEmpty, Set(options.groups.map(\.id)).count == options.groups.count else { throw error }
            case "INDEPENDENT":
                guard args.isEmpty, !options.groups.isEmpty else { throw error }
                options.independent = true
            case "DIVERGING", "SEQUENTIAL":
                guard seen.contains("GRADIENT"), !(seen.contains("DIVERGING") && seen.contains("SEQUENTIAL")),
                      args.count <= 1 else { throw error }
                if key == "DIVERGING" {
                    if let argument = args.first {
                        guard let center = try scalarArgument(argument, sheet: sheet) else { throw error }
                        options.center = center
                    }
                } else {
                    let direction = try args.first.map { try seriesInteger($0, sheet: sheet) } ?? 1
                    guard direction != 0, let gradient = BinnedScatterPlot.Gradient(rawValue: direction) else { throw error }
                    options.gradient = gradient
                }
            case "SAME":
                let axes = try args.map { try seriesInteger($0, sheet: sheet) }
                options.same = Set(axes)
                guard !axes.isEmpty, axes.count == options.same.count,
                      axes.allSatisfy({ (1...3).contains($0) }) else { throw error }
            default:
                guard args.isEmpty else { throw error }
            }
        }
        guard seen.contains("BINNED") else { throw invalid }
        let reports = try BinnedScatterPlot.make(pairs, options: options, cancellation: cancellation)
        return zip(pairs, reports).map { pair, plots in
            let sources = [pair.y, pair.x] + [options.mean].compactMap { $0 } + options.groups
            var run = AnalysisRun(title: BinnedScatterPlot.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), metrics: [])
            run.minitabTables = plots.flatMap { $0.tables() }
            run.minitabSourceColumns = sources.map(\.id)
            run.minitabCommandLines = command.text.components(separatedBy: .newlines)
            return run
        }
    }

    private static func xyPlot(_ command: Command, verb: Verb, y: Column, x: Column, sheet: Worksheet,
                               cancellation: () throws -> Void) throws -> AnalysisRun {
        var options = MarginalPlot.Options()
        let isBubble = verb == .bubblePlot
        let scatter = verb == .scatterPlot || isBubble
        if scatter { options.margins = .none }
        var bubbles = BubblePlot.Options()
        var sizeColumn: Column?, colorColumn: Column?
        var currentAxis: Int?
        var title: String?
        var frequency: Column?
        var symbolColumns: [Column]?
        var regressionColumns: [Column]?
        var selection: (exclude: Bool, rows: Set<Int>)?
        var pendingExclusion: Bool?
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(verb.rawValue).")
            guard !clause.tokens[0].quoted else { throw invalid }
            let repeatable = ["AXLABEL", "REFERENCE", "MGRID", "NOMGRID", "NOGRID"].contains(clause.verb)
                || (isBubble && ["SCALE", "MIN", "MAX", "LOGS", "LOGE"].contains(clause.verb))
            guard repeatable || used.insert(clause.verb).inserted else { throw invalid }
            guard pendingExclusion == nil || ["ROWS", "WHERE"].contains(clause.verb) else { throw invalid }
            switch clause.verb {
            case "OPTION":
                guard !scatter, args.count == 1, let style = MarginalPlot.Style(rawValue: try seriesInteger(args[0], sheet: sheet)) else { throw invalid }
                options.style = style
            case "MARGIN":
                if isBubble {
                    guard used.contains("PANEL"), args.count == 1, let margin = try scalarArgument(args[0], sheet: sheet),
                          (0...0.25).contains(margin) else { throw invalid }
                    bubbles.layout.margin = margin
                    continue
                }
                guard !scatter, args.count == 1, let side = MarginalPlot.Margins(rawValue: try seriesInteger(args[0], sheet: sheet)),
                      side == .x || side == .y else { throw invalid }
                options.margins = side
            case "FREQUENCY":
                guard !isBubble, args.count == 1 else { throw invalid }
                frequency = try column(args[0], in: sheet)
            case "TITLE", "WTITLE":
                guard args.count == 1, args[0].quoted, !args[0].value.isEmpty else { throw invalid }
                title = args[0].value
            case "SYMBOL", "REGRESS":
                guard verb == .scatterPlot else { throw invalid }
                let groups = try expandColumns(args).map { try column($0, in: sheet) }
                guard groups.count <= 3, Set(groups.map(\.id)).count == groups.count else { throw invalid }
                if clause.verb == "SYMBOL" { symbolColumns = groups }
                else { regressionColumns = groups }
            case "AXLABEL":
                guard args.count == 2 else { throw invalid }
                let axis = try seriesInteger(args[0], sheet: sheet)
                let label = args[1].quoted ? args[1].value : try column(args[1], in: sheet).name
                if axis == 1 { options.xLabel = label }
                else if axis == 2 { options.yLabel = label }
                else { throw invalid }
            case "REFERENCE":
                guard args.count >= 2 else { throw invalid }
                let axis = try seriesInteger(args[0], sheet: sheet)
                guard axis == 1 || axis == 2 else { throw invalid }
                var positions = axis == 1 ? options.xReferences : options.yReferences
                for token in args.dropFirst() {
                    if let number = try scalarArgument(token, sheet: sheet) { positions.append(number) }
                    else { positions += try column(token, in: sheet).sampleNumbers.compactMap { $0 } }
                    guard positions.count <= 2_048 else { throw invalid }
                }
                guard positions.allSatisfy(\.isFinite) else { throw invalid }
                if axis == 1 { options.xReferences = positions }
                else { options.yReferences = positions }
            case "MGRID", "NOMGRID", "NOGRID":
                let axes = try args.map { try seriesInteger($0, sheet: sheet) }
                guard axes.allSatisfy({ (1...2).contains($0) }) else { throw invalid }
                if clause.verb == "NOGRID" {
                    if axes.isEmpty || axes.contains(1) { options.xGrid = false }
                    if axes.isEmpty || axes.contains(2) { options.yGrid = false }
                } else {
                    if axes.isEmpty || axes.contains(1) { options.xMinorGrid = clause.verb == "MGRID" }
                    if axes.isEmpty || axes.contains(2) { options.yMinorGrid = clause.verb == "MGRID" }
                }
            case "BSIZE":
                guard isBubble, args.count == 1 else { throw invalid }
                sizeColumn = try column(args[0], in: sheet)
            case "BSYMBOL":
                guard isBubble else { throw invalid }
                let groups = try expandColumns(args).map { try column($0, in: sheet) }
                guard groups.count <= 3, Set(groups.map(\.id)).count == groups.count else { throw invalid }
                symbolColumns = groups
            case "BSCALE":
                guard isBubble, !used.contains("NOSCALE"), args.count == 1,
                      let size = try scalarArgument(args[0], sheet: sheet), size > 0, size <= 100 else { throw invalid }
                bubbles.maximumSize = size
            case "NOSCALE":
                guard isBubble, !used.contains("BSCALE"), args.isEmpty else { throw invalid }
                bubbles.usesSymbolSizes = true
            case "COLOR":
                guard isBubble, !args.isEmpty else { throw invalid }
                if args.count == 1, try scalarArgument(args[0], sheet: sheet) == nil {
                    colorColumn = try column(args[0], in: sheet)
                }
                let values = try colorColumn?.sampleNumbers.compactMap { $0 } ?? args.map {
                    guard let number = try scalarArgument($0, sheet: sheet) else { throw invalid }
                    return number
                }
                bubbles.colorCodes = try values.map {
                    guard let code = Int(exactly: $0), BubblePlot.validColor(code) else { throw invalid }
                    return code
                }
                guard !bubbles.colorCodes.isEmpty else { throw invalid }
            case "PANEL":
                guard isBubble else { throw invalid }
                bubbles.panels = try expandColumns(args).map { try column($0, in: sheet) }
                guard bubbles.panels.count <= 2, Set(bubbles.panels.map(\.id)).count == bubbles.panels.count else { throw invalid }
            case "RC":
                guard isBubble, used.contains("PANEL"), args.count == 2 else { throw invalid }
                bubbles.layout.rows = try seriesInteger(args[0], sheet: sheet)
                bubbles.layout.columns = try seriesInteger(args[1], sheet: sheet)
                guard bubbles.layout.isValid(for: 1) else { throw invalid }
            case "SCALE":
                guard isBubble, args.count == 1 else { throw invalid }
                let axis = try seriesInteger(args[0], sheet: sheet)
                guard (1...2).contains(axis) else { throw invalid }
                currentAxis = axis
            case "MIN", "MAX", "LOGS", "LOGE":
                guard isBubble, let axis = currentAxis else { throw invalid }
                var settings = axis == 1 ? bubbles.x : bubbles.y
                if clause.verb == "LOGE" {
                    guard args.isEmpty, settings.logBase == nil else { throw invalid }
                    settings.logBase = exp(1)
                } else {
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw invalid }
                    switch clause.verb {
                    case "MIN":
                        guard settings.minimum == nil else { throw invalid }
                        settings.minimum = value
                    case "MAX":
                        guard settings.maximum == nil else { throw invalid }
                        settings.maximum = value
                    default:
                        guard settings.logBase == nil, (2...10).contains(value), Int(exactly: value) != nil else { throw invalid }
                        settings.logBase = value
                    }
                }
                if axis == 1 { bubbles.x = settings } else { bubbles.y = settings }
            case "DATLAB", "ROWNUM", "YVALUE":
                guard isBubble else { throw invalid }
                if clause.verb == "DATLAB" {
                    guard args.count <= 1 else { throw invalid }
                    if let argument = args.first { bubbles.label = try column(argument, in: sheet) }
                    else { bubbles.labelsY = true }
                } else {
                    guard used.contains("DATLAB"), args.isEmpty, bubbles.label == nil,
                          !(used.contains("YVALUE") && used.contains("ROWNUM")) else { throw invalid }
                    bubbles.labelsRow = clause.verb == "ROWNUM"
                    bubbles.labelsY = !bubbles.labelsRow
                }
            case "SUBTITLE", "FOOTNOTE":
                guard isBubble, args.count == 1, args[0].quoted else { throw invalid }
                if clause.verb == "SUBTITLE" { bubbles.subtitle = args[0].value }
                else { bubbles.footnote = args[0].value }
            case "LEGEND", "NOLEGEND", "NOMISS", "NOEMPTY", "NOALTERNATE":
                guard isBubble, args.isEmpty, !(used.contains("LEGEND") && used.contains("NOLEGEND")) else { throw invalid }
                if clause.verb == "NOLEGEND" { bubbles.showsLegend = false }
                if clause.verb == "NOMISS" { bubbles.omitMissing = true }
            case "INCLUDE", "EXCLUDE":
                guard args.isEmpty, selection == nil else { throw invalid }
                pendingExclusion = clause.verb == "EXCLUDE"
            case "ROWS", "WHERE":
                guard let exclude = pendingExclusion, !args.isEmpty else { throw invalid }
                let rows: Set<Int>
                if clause.verb == "WHERE" {
                    guard args.count == 1, args[0].quoted else { throw invalid }
                    let condition = try SessionCalculator.evaluateFormula(args[0].value, in: sheet, cancellation: cancellation)
                    guard condition.kind == .numeric else { throw invalid }
                    rows = Set((0..<x.dataRowCount).compactMap { (condition.element(at: $0).number ?? 0) != 0 ? $0 + 1 : nil })
                } else {
                    rows = try plotRows(args, length: x.dataRowCount, in: sheet, invalid: invalid)
                }
                selection = (exclude, rows)
                pendingExclusion = nil
            default:
                throw invalid
            }
        }
        guard pendingExclusion == nil else { throw SigmaError.invalid("После INCLUDE или EXCLUDE задайте ROWS или WHERE.") }
        if let symbolColumns, let regressionColumns, !symbolColumns.isEmpty, !regressionColumns.isEmpty,
           symbolColumns.map(\.id) != regressionColumns.map(\.id) {
            throw SigmaError.invalid("Для значков и групповых линий укажите один и тот же набор столбцов группировки.")
        }
        options.groupColumns = (symbolColumns?.isEmpty == false ? symbolColumns : regressionColumns) ?? []
        options.regress = regressionColumns != nil
        options.regressByGroup = regressionColumns?.isEmpty == false
        options.showsSymbols = symbolColumns != nil || !options.regress
        if isBubble {
            guard let sizeColumn else { throw SigmaError.invalid("Добавьте BSIZE со столбцом размеров пузырьков.") }
            let sources = [y, x, sizeColumn] + options.groupColumns + bubbles.panels + [bubbles.label, colorColumn].compactMap { $0 }
            var run = AnalysisRun(title: title ?? BubblePlot.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), metrics: [])
            run.minitabTables = try BubblePlot.tables(x: x, y: y, size: sizeColumn, selection: selection,
                                                     scatter: options, options: bubbles, cancellation: cancellation)
            run.minitabSourceColumns = sources.map(\.id)
            run.minitabCommandLines = command.text.components(separatedBy: .newlines)
            return run
        }
        var run = AnalysisRun(title: title ?? (scatter ? "Диаграмма рассеяния" : MarginalPlot.title), worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: [y.name, x.name] + options.groupColumns.map(\.name), metrics: [])
        run.minitabTables = try MarginalPlot.tables(x: x, y: y, frequency: frequency, selectedRows: selection?.rows,
                                                    exclude: selection?.exclude ?? false, options: options, cancellation: cancellation)
        run.minitabSourceColumns = [y.id, x.id] + options.groupColumns.map(\.id) + (frequency.map { [$0.id] } ?? [])
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return run
    }

    private static func matrixPlot(_ command: Command, arguments: [Token], sheet: Worksheet) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Укажите 2–20 числовых столбцов или два списка вида (Y1 Y2) * (X1 X2).")
        let separators = arguments.indices.filter { !arguments[$0].quoted && arguments[$0].value == "*" }
        let splitAt: Int?
        let names: [Token]
        if let separator = separators.first {
            guard separators.count == 1 else { throw invalid }
            let y = arguments[..<separator], x = arguments.dropFirst(separator + 1)
            guard [y, x].allSatisfy({ $0.first?.value == "(" && $0.last?.value == ")" }),
                  y.first?.quoted == false, y.last?.quoted == false,
                  x.first?.quoted == false, x.last?.quoted == false else { throw invalid }
            let rowBlocks = try columnBlocks(y), xBlocks = try columnBlocks(x)
            guard rowBlocks.count == 1, xBlocks.count == 1,
                  let rows = rowBlocks.first, let columns = xBlocks.first,
                  (1...20).contains(rows.count), (1...20).contains(columns.count) else { throw invalid }
            splitAt = rows.count
            names = rows + columns
        } else {
            names = try expandColumns(arguments)
            guard (2...20).contains(names.count) else { throw invalid }
            splitAt = nil
        }
        let inputs = try names.map { try column($0, in: sheet) }
        guard inputs.allSatisfy({ $0.kind == .numeric }) else { throw invalid }
        let yCount = splitAt ?? inputs.count
        guard Set(inputs.prefix(yCount).map(\.id)).count == yCount,
              Set(inputs.dropFirst(yCount).map(\.id)).count == inputs.count - yCount else { throw invalid }
        guard (inputs.map(\.dataRowCount).max() ?? 0) <= WorkbookReading.maxCells / inputs.count else { throw Statistics.rangeError }

        var layout: CorrelationMatrixPlot.Layout?
        var boundary: Bool?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let invalidOption = AtLine(number: clause.number, detail: "Проверьте подкоманду MATRIXPLOT.")
            guard splitAt == nil, clause.tokens.count == 1 else { throw invalidOption }
            if let choice = CorrelationMatrixPlot.Layout(rawValue: clause.verb), layout == nil {
                layout = choice
            } else if ["BOUNDARY", "DIAGONAL"].contains(clause.verb), boundary == nil {
                boundary = clause.verb == "BOUNDARY"
            } else {
                throw invalidOption
            }
        }
        var run = AnalysisRun(title: "Матрица диаграмм рассеяния", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: inputs.map(\.name), metrics: [])
        run.minitabTables = CorrelationMatrixPlot.tables(columns: inputs, layout: layout ?? .FULL, annotation: .NOSTATS,
                                                         rowVariables: splitAt, boundaryLabels: boundary ?? (splitAt != nil))
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        run.minitabSourceColumns = inputs.reduce(into: []) { ids, column in
            if !ids.contains(column.id) { ids.append(column.id) }
        }
        return run
    }

    private static func correlogram(_ command: Command, arguments: [Token], sheet: Worksheet,
                                    cancellation: () throws -> Void) throws -> AnalysisRun {
        let inputs = try expandColumns(arguments).map { try column($0, in: sheet) }
        let keys = ["MULTIPLE", "INDEPENDENT", "GRADIENT", "DIVERGING", "SEQUENTIAL", "R"]
        var used = Set<String>(), groups: [Column] = [], gradient: GraphColorGradient?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для GCORRELATION.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || String($0.prefix(4)) == clause.verb }),
                  used.insert(key).inserted else { throw invalid }
            switch key {
            case "MULTIPLE":
                groups = try expandColumns(args).map { try column($0, in: sheet) }
                guard !groups.isEmpty, Set(groups.map(\.id)).count == groups.count else { throw invalid }
            case "INDEPENDENT":
                guard args.isEmpty, !groups.isEmpty else { throw invalid }
            case "DIVERGING", "SEQUENTIAL":
                guard used.contains("GRADIENT"), gradient == nil else { throw invalid }
                if key == "DIVERGING" {
                    guard args.isEmpty else { throw invalid }
                    gradient = .diverging
                } else {
                    guard args.count <= 1 else { throw invalid }
                    let direction = try args.first.map { try seriesInteger($0, sheet: sheet) } ?? 1
                    guard direction != 0, let chosen = GraphColorGradient(rawValue: direction) else { throw invalid }
                    gradient = chosen
                }
            default:
                guard args.isEmpty else { throw invalid }
            }
        }
        var run = AnalysisRun(title: Correlogram.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: (inputs + groups).map(\.name), metrics: [])
        run.minitabTables = try Correlogram.tables(inputs: inputs, groups: groups, independent: used.contains("INDEPENDENT"),
                                                   gradient: gradient, showsValues: used.contains("R"), cancellation: cancellation)
        run.minitabSourceColumns = (inputs + groups).map(\.id)
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return run
    }

    private static func scatterPlots3D(_ command: Command, sheet: Worksheet, surface: Bool, cancellation: () throws -> Void)
        throws -> ([AnalysisRun], GraphExport?) {
        let verb = surface ? "SURFACEPLOT" : "PLTX"
        let blocks = try command.main.tokens.dropFirst().split(omittingEmptySubsequences: false) {
            !$0.quoted && $0.value == "*"
        }.map(columnBlocks)
        guard blocks.count == 3, blocks[0].count == 1,
              blocks[1].count == 1, blocks[1][0].count == 1,
              blocks[2].count == 1, blocks[2][0].count == 1 else {
            throw SigmaError.invalid("Укажите \(verb) Столбец_Z * Столбец_Y * Столбец_X.")
        }
        let x = try column(blocks[2][0][0], in: sheet)
        let y = try column(blocks[1][0][0], in: sheet)
        let zs = try blocks[0][0].map { try column($0, in: sheet) }
        guard (1...300).contains(zs.count), Set(zs.map(\.id)).count == zs.count else {
            throw SigmaError.invalid("Укажите до 300 разных столбцов Z.")
        }
        let length = ([x, y] + zs).map(\.dataRowCount).max() ?? 0
        enum Display { case symbol, project, jitter, scale, surface, light }
        var context: Display?
        var settings = ScatterPlot3D.Settings()
        if surface { settings.surfacePlot = true }
        var mesh = ContourPlot.Settings()
        var style = ScatterPlot3D.SurfaceStyle()
        var fitted = false
        var resolution: [Int?] = [nil, nil]
        var light: Int?
        var groups: [Column] = []
        var showSymbol = false, showProject = false
        var include: Bool?, selection: Set<Int>?, axis: Int?, path: String?
        let keys = ["SYMBOL", "PROJECT", "GROUP", "BASE", "DIRECTION", "JITTER", "NOJITTER", "TYPE", "COLOR", "SIZE",
                    "SCALE", "MIN", "MAX", "TICK", "NMAJOR", "AXLABEL", "REFERENCE", "MGRID", "NOGRID", "NOMGRID",
                    "VASPECT", "VBOX", "VFIELD", "VPOSITION", "VUP", "DATA", "TITLE", "WTITLE", "SUBTITLE", "FOOTNOTE",
                    "NODTITLE", "NODSUBTITLE", "NODFOOTNOTE", "LEGEND", "NOLEGEND", "INCLUDE", "EXCLUDE", "ROWS",
                    "WHERE", "NOEMPTY", "NOMISS", "GSAVE", "PNGC"]
        let surfaceKeys = ["APOLYNOMIAL", "DISTANCE", "NOSTANDARDIZE", "POWER", "NMESH", "WIREFRAME",
                           "SFIT", "ESIZE", "ECOLOR", "LBRIGHT", "LIGHT", "VISIBILITY"]
        let allowed = surface ? keys + surfaceKeys : keys
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(verb).")
            guard !clause.tokens[0].quoted,
                  let key = allowed.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }) else { throw invalid }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
                return value
            }
            func numbers() throws -> [Double] {
                if args.count == 1, try scalarArgument(args[0], sheet: sheet) == nil {
                    let source = try column(args[0], in: sheet)
                    guard source.kind == .numeric else { throw invalid }
                    let values = source.sampleNumbers
                    if key == "BASE", values.contains(nil) { throw invalid }
                    return values.compactMap { $0 }
                }
                return try args.map(number)
            }
            func only() throws -> Double {
                guard args.count == 1 else { throw invalid }
                return try number(args[0])
            }
            func integer() throws -> Int {
                guard let value = Int(exactly: try only()) else { throw invalid }
                return value
            }
            func direction(_ token: Token) throws -> Int {
                guard let value = Int(exactly: try number(token)), (1...3).contains(value) else { throw invalid }
                return value - 1
            }
            switch key {
            case "PROJECT", "SYMBOL", "GROUP":
                if key == "PROJECT" { context = .project; showProject = true }
                if key == "SYMBOL" { context = .symbol; showSymbol = true }
                if !args.isEmpty {
                    let selected = try expandColumns(args).map { try column($0, in: sheet) }
                    guard (1...3).contains(selected.count), groups.isEmpty || groups.map(\.id) == selected.map(\.id) else {
                        throw invalid
                    }
                    groups = selected
                } else if key == "GROUP" { throw invalid }
            case "APOLYNOMIAL", "DISTANCE", "NOSTANDARDIZE", "WIREFRAME", "SFIT":
                guard args.isEmpty else { throw invalid }
                switch key {
                case "APOLYNOMIAL", "DISTANCE": mesh.polynomial = key == "APOLYNOMIAL"
                case "NOSTANDARDIZE": mesh.standardize = false
                case "WIREFRAME": style.wireframe = true
                default: context = .surface; fitted = true
                }
            case "POWER":
                let power = try integer()
                guard (1...12).contains(power) else { throw invalid }
                mesh.distancePower = power
            case "NMESH":
                guard args.count == 2, let count = Int(exactly: try number(args[1])), (2...200).contains(count) else { throw invalid }
                let axis = try direction(args[0])
                guard axis < 2 else { throw invalid }
                resolution[axis] = count
                if axis == 0 { mesh.xMesh = count } else { mesh.yMesh = count }
            case "ESIZE", "ECOLOR":
                guard context == .surface else { throw invalid }
                if key == "ESIZE" { style.edgeWidth = try only() } else { style.edgeColor = try integer() }
            case "LBRIGHT":
                style.brightness = try integer()
                guard (0...100).contains(style.brightness) else { throw invalid }
            case "LIGHT":
                guard args.count == 4, let index = Int(exactly: try number(args[0])), (1...3).contains(index) else { throw invalid }
                let position = try SIMD3(number(args[1]), number(args[2]), number(args[3]))
                style.lights[index] = .init(position: position, color: style.lights[index]?.color,
                                            visible: style.lights[index]?.visible ?? true)
                light = index
                context = .light
            case "VISIBILITY":
                guard context == .light, let light else { throw invalid }
                let flag = try integer()
                guard (0...1).contains(flag) else { throw invalid }
                style.lights[light]?.visible = flag == 0
            case "DIRECTION":
                guard context == .project, args.count == 1 else { throw invalid }
                settings.direction = try direction(args[0]) + 1
            case "BASE":
                if context == .jitter {
                    let value = try integer()
                    guard value >= 0 else { throw invalid }
                    settings.jitterSeed = UInt64(value)
                } else {
                    guard context == .project, !args.isEmpty else { throw invalid }
                    settings.bases = try numbers()
                }
            case "TYPE", "COLOR", "SIZE":
                if context == .surface {
                    guard key == "COLOR" else { throw invalid }
                    style.color = try integer()
                } else if context == .light {
                    guard key == "COLOR", let light else { throw invalid }
                    style.lights[light]?.color = try integer()
                } else if context == .project {
                    if key == "TYPE" {
                        let value = try integer()
                        guard (0...11).contains(value) else { throw invalid }
                        settings.projectionType = value
                    }
                    if key == "COLOR" { settings.projectionColor = try integer() }
                    if key == "SIZE" { settings.projectionWidth = try only() }
                } else {
                    guard context == .symbol else { throw invalid }
                    if key == "TYPE" { settings.symbol = try integer() }
                    if key == "COLOR" { settings.color = try integer() }
                    if key == "SIZE" { settings.symbolSize = try only() }
                }
            case "JITTER":
                context = .jitter
                let values = try args.map(number)
                guard values.isEmpty || (2...3).contains(values.count) else { throw invalid }
                settings.jitter = values.isEmpty ? SIMD3(repeating: 0.015)
                    : SIMD3(values[0], values[1], values.count == 3 ? values[2] : 0)
            case "SCALE":
                guard args.count == 1 else { throw invalid }
                context = .scale
                axis = try direction(args[0])
            case "MIN", "MAX", "TICK", "NMAJOR":
                guard context == .scale, let axis else { throw invalid }
                if key == "MIN" { settings.axes[axis].minimum = try only() }
                if key == "MAX" { settings.axes[axis].maximum = try only() }
                if key == "TICK" {
                    guard settings.axes[axis].tickCount == nil else { throw invalid }
                    settings.axes[axis].ticks = try numbers()
                }
                if key == "NMAJOR" {
                    guard settings.axes[axis].ticks == nil else { throw invalid }
                    settings.axes[axis].tickCount = try integer()
                }
            case "AXLABEL", "REFERENCE":
                guard args.count >= 2 else { throw invalid }
                let index = try direction(args[0])
                if key == "AXLABEL" {
                    guard args.count == 2, args[1].quoted else { throw invalid }
                    settings.axes[index].label = args[1].value
                } else {
                    settings.axes[index].references += try args.dropFirst().map(number)
                }
            case "MGRID", "NOGRID", "NOMGRID":
                let axes = args.isEmpty ? [0, 1, 2] : try args.map(direction)
                for index in axes { settings.axes[index].grid = key == "MGRID" }
            case "VASPECT", "VPOSITION", "VUP":
                if key == "VASPECT", args.isEmpty {
                    settings.aspect = nil
                    continue
                }
                guard args.count == 3 else { throw invalid }
                let values = try args.map(number)
                let vector = SIMD3(values[0], values[1], values[2])
                if key == "VASPECT" { settings.aspect = vector }
                if key == "VPOSITION" { settings.position = vector }
                if key == "VUP" { settings.up = vector }
            case "VBOX":
                settings.box = try integer()
            case "VFIELD":
                guard args.count == 2 else { throw invalid }
                settings.field = try SIMD2(number(args[0]), number(args[1]))
            case "DATA":
                guard args.isEmpty || args.count == 4 else { throw invalid }
                if !args.isEmpty {
                    let values = try args.map(number)
                    settings.dataRegion = SIMD4(values[0], values[1], values[2], values[3])
                }
            case "TITLE", "WTITLE", "SUBTITLE", "FOOTNOTE":
                guard args.count == 1, args[0].quoted else { throw invalid }
                switch key {
                case "TITLE": settings.title = args[0].value
                case "WTITLE": settings.windowTitle = args[0].value
                case "SUBTITLE": settings.subtitle = args[0].value
                default: settings.footnote = args[0].value
                }
            case "ROWS", "WHERE":
                guard let mode = include, selection == nil, !args.isEmpty else { throw invalid }
                let selected: Set<Int>
                if key == "ROWS" {
                    selected = try plotRows(args, length: length, in: sheet, invalid: invalid)
                } else {
                    guard args.count == 1, args[0].quoted else { throw invalid }
                    let values = try SessionCalculator.evaluateFormula(args[0].value, in: sheet, cancellation: cancellation)
                    guard values.kind == .numeric else { throw invalid }
                    selected = Set((0..<length).compactMap { (values.element(at: $0).number ?? 0) == 0 ? nil : $0 + 1 })
                }
                selection = mode ? selected : Set(1...max(1, length)).subtracting(selected)
                include = nil
            case "GSAVE":
                guard args.count == 1, args[0].quoted,
                      !args[0].value.trimmingCharacters(in: .whitespaces).isEmpty,
                      ["", "png"].contains((args[0].value as NSString).pathExtension.lowercased()) else { throw invalid }
                path = args[0].value
            default:
                guard args.isEmpty else { throw invalid }
                switch key {
                case "NOJITTER": settings.jitter = .zero
                case "NODTITLE": settings.title = ""
                case "NODSUBTITLE": settings.subtitle = nil
                case "NODFOOTNOTE": settings.footnote = nil
                case "LEGEND", "NOLEGEND": settings.legend = key == "LEGEND"
                case "INCLUDE", "EXCLUDE":
                    guard include == nil, selection == nil else { throw invalid }
                    include = key == "INCLUDE"
                case "NOMISS": settings.omitMissing = true
                case "NOEMPTY": break
                case "PNGC": guard path != nil else { throw invalid }
                default: throw invalid
                }
            }
        }
        guard include == nil else { throw SigmaError.invalid("После отбора \(verb) укажите ROWS или WHERE.") }
        settings.projects = showProject
        settings.symbols = showSymbol || (!surface && !showProject)
        let showFit = surface && (fitted || !showProject && !showSymbol)
        if showFit { settings.surfaceStyle = style }
        if surface, !style.valid { throw SigmaError.invalid("Проверьте цвет, каркас и освещение SURFACEPLOT.") }
        var plots: [ScatterPlot3D] = [], reports: [AnalysisRun] = []
        var budget = WorkbookReading.maxCells
        let width = 4 + groups.count + (settings.projects ? 1 : 0)
        for z in zs {
            let plot = try ScatterPlot3D.make(columns: [x, y, z], groups: groups, selection: selection,
                                              settings: settings, fit: showFit ? mesh : nil, resolution: resolution,
                                              cancellation: cancellation)
            budget -= plot.points.count * width
            if let mesh = plot.mesh { budget -= (mesh.xs.count + 1) * (mesh.ys.count + 1) }
            guard budget >= 0 else { throw Statistics.rangeError }
            plots.append(plot)
            reports.append(try plot.report(in: sheet, sources: [z, y, x] + groups, command: command.text))
        }
        return (reports, path.map { GraphExport(path: $0, plot: .scatter3D(plots)) })
    }

    private static func contourPlots(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> ([AnalysisRun], GraphExport?) {
        let groups = try command.main.tokens.dropFirst().split(omittingEmptySubsequences: false) {
            !$0.quoted && $0.value == "*"
        }.map(columnBlocks)
        guard groups.count == 3, groups[0].count == 1,
              let vertical = groups[1].first, groups[1].count == 1, vertical.count == 1,
              let horizontal = groups[2].first, groups[2].count == 1, horizontal.count == 1 else {
            throw SigmaError.invalid("Укажите CONTOURPLOT Столбец_Z * Столбец_Y * Столбец_X.")
        }
        let x = try column(horizontal[0], in: sheet), y = try column(vertical[0], in: sheet)
        let responses = try groups[0][0].map { try column($0, in: sheet) }
        guard (1...300).contains(responses.count), Set(responses.map(\.id)).count == responses.count else {
            throw SigmaError.invalid("Укажите до 300 разных столбцов Z.")
        }
        let length = x.dataRowCount
        var settings = ContourPlot.Settings()
        var include: Bool?, selection: Set<Int>?, axis: Int?, path: String?
        var display = false
        let keys = ["DISTANCE", "APOLYNOMIAL", "POWER", "NOSTANDARDIZE", "NMESH", "LEVELS", "NLEVELS",
                    "AREA", "CONNECT", "SYMBOL", "COLOR", "SCALE", "MIN", "MAX", "LOGS", "LOGE",
                    "AXLABEL", "REFERENCE", "MGRID", "NOGRID", "NOMGRID", "LEGEND", "NOLEGEND", "NOFRAME",
                    "TITLE", "WTITLE", "SUBTITLE", "FOOTNOTE", "INCLUDE", "EXCLUDE", "ROWS", "WHERE", "GSAVE", "PNGC"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для CONTOURPLOT.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }) else { throw invalid }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
                return value
            }
            func numbers(_ values: [Token]) throws -> [Double] {
                if values.count == 1, try scalarArgument(values[0], sheet: sheet) == nil {
                    let source = try column(values[0], in: sheet)
                    guard source.kind == .numeric else { throw invalid }
                    return source.sampleNumbers.compactMap { $0 }
                }
                return try values.map(number)
            }
            switch key {
            case "POWER", "NLEVELS", "SCALE":
                guard args.count == 1 else { throw invalid }
                let value = try seriesInteger(args[0], sheet: sheet)
                if key == "POWER" {
                    guard (1...12).contains(value) else { throw invalid }
                    settings.distancePower = value
                } else if key == "NLEVELS" {
                    guard (2...11).contains(value) else { throw invalid }
                    settings.levelCount = value
                    settings.levels = nil
                } else {
                    guard (1...2).contains(value) else { throw invalid }
                    axis = value
                }
            case "NMESH":
                guard args.count == 2 else { throw invalid }
                let direction = try seriesInteger(args[0], sheet: sheet)
                let count = try seriesInteger(args[1], sheet: sheet)
                guard (1...2).contains(direction), (2...200).contains(count) else { throw invalid }
                if direction == 1 { settings.xMesh = count } else { settings.yMesh = count }
            case "LEVELS":
                settings.levels = try numbers(args).sorted()
                settings.levelCount = nil
            case "COLOR":
                let values = try numbers(args)
                let colors = values.compactMap(Int.init(exactly:))
                guard (1...12).contains(colors.count), colors.count == values.count,
                      colors.allSatisfy(BubblePlot.validColor) else { throw invalid }
                settings.colors = colors
            case "MIN", "MAX", "LOGS", "LOGE":
                guard let axis else { throw invalid }
                var selected = axis == 1 ? settings.x : settings.y
                if key == "LOGE" {
                    guard args.isEmpty else { throw invalid }
                    selected.logBase = exp(1)
                } else {
                    guard args.count == 1 else { throw invalid }
                    let value = try number(args[0])
                    if key == "MIN" { selected.minimum = value }
                    else if key == "MAX" { selected.maximum = value }
                    else {
                        guard (2...10).contains(value) else { throw invalid }
                        selected.logBase = value
                    }
                }
                if axis == 1 { settings.x = selected } else { settings.y = selected }
            case "AXLABEL", "REFERENCE":
                guard args.count >= 2 else { throw invalid }
                let direction = try seriesInteger(args[0], sheet: sheet)
                guard (1...2).contains(direction) else { throw invalid }
                var selected = direction == 1 ? settings.x : settings.y
                if key == "AXLABEL" {
                    guard args.count == 2, args[1].quoted else { throw invalid }
                    selected.label = args[1].value
                } else {
                    selected.references += try numbers(Array(args.dropFirst()))
                }
                if direction == 1 { settings.x = selected } else { settings.y = selected }
            case "MGRID", "NOGRID", "NOMGRID":
                let axes = try args.map { try seriesInteger($0, sheet: sheet) }
                guard axes.allSatisfy({ (1...2).contains($0) }) else { throw invalid }
                if axes.isEmpty || axes.contains(1) { settings.x.grid = key == "MGRID" }
                if axes.isEmpty || axes.contains(2) { settings.y.grid = key == "MGRID" }
            case "TITLE", "WTITLE", "SUBTITLE", "FOOTNOTE":
                guard args.count == 1, args[0].quoted else { throw invalid }
                switch key {
                case "TITLE": settings.title = args[0].value
                case "WTITLE": settings.windowTitle = args[0].value
                case "SUBTITLE": settings.subtitle = args[0].value
                default: settings.footnote = args[0].value
                }
            case "ROWS", "WHERE":
                guard let mode = include, selection == nil, !args.isEmpty else { throw invalid }
                let selected: Set<Int>
                if key == "WHERE" {
                    guard args.count == 1, args[0].quoted else { throw invalid }
                    let values = try SessionCalculator.evaluateFormula(args[0].value, in: sheet, cancellation: cancellation)
                    guard values.kind == .numeric else { throw invalid }
                    selected = Set((0..<length).compactMap { (values.element(at: $0).number ?? 0) == 0 ? nil : $0 + 1 })
                } else {
                    selected = try plotRows(args, length: length, in: sheet, invalid: invalid)
                }
                selection = mode ? selected : Set(1...max(1, length)).subtracting(selected)
                include = nil
            case "GSAVE":
                guard args.count == 1, args[0].quoted,
                      !args[0].value.trimmingCharacters(in: .whitespaces).isEmpty,
                      ["", "png"].contains((args[0].value as NSString).pathExtension.lowercased()) else { throw invalid }
                path = args[0].value
            default:
                guard args.isEmpty else { throw invalid }
                switch key {
                case "DISTANCE": settings.polynomial = false
                case "APOLYNOMIAL": settings.polynomial = true
                case "NOSTANDARDIZE": settings.standardize = false
                case "AREA", "CONNECT", "SYMBOL":
                    if !display { display = true; settings.showsArea = false }
                    if key == "AREA" { settings.showsArea = true }
                    if key == "CONNECT" { settings.showsLines = true }
                    if key == "SYMBOL" { settings.showsSymbols = true }
                case "INCLUDE", "EXCLUDE":
                    guard include == nil, selection == nil else { throw invalid }
                    include = key == "INCLUDE"
                case "LEGEND", "NOLEGEND": settings.showsLegend = key == "LEGEND"
                case "NOFRAME": settings.showsFrame = false
                case "PNGC": guard path != nil else { throw invalid }
                default: throw invalid
                }
            }
        }
        guard include == nil else { throw SigmaError.invalid("После отбора CONTOURPLOT укажите ROWS или WHERE.") }
        var plots: [ContourPlot] = [], reports: [AnalysisRun] = []
        var budget = WorkbookReading.maxCells
        for response in responses {
            let plot = try ContourPlot.make(x: x, y: y, z: response, selection: selection, settings: settings, cancellation: cancellation)
            budget -= (plot.xs.count + 1) * (plot.ys.count + 1) + 4 * plot.samples.count + 1
            guard budget >= 0 else { throw Statistics.rangeError }
            plots.append(plot)
            reports.append(try plot.report(in: sheet, sourceColumns: [response, y, x], command: command.text))
        }
        return (reports, path.map { GraphExport(path: $0, plot: .contours(plots)) })
    }

    private static func waferPlots(_ command: Command, arguments: [Token], sheet: Worksheet,
                                   cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let parts = arguments.split(omittingEmptySubsequences: false) { !$0.quoted && $0.value == "*" }
        guard parts.count == 3, parts.allSatisfy({ $0.count == 1 }) else {
            throw SigmaError.invalid("Укажите WAFERPLOT Отклик * Y * X.")
        }
        let inputs = try parts.map { try column($0.first!, in: sheet) }
        var options = WaferPlot.Options()
        var group: Column?
        var statistic: WaferPlot.Statistic?, palette: WaferPlot.Gradient?
        var axis: Int?, seen = Set<String>(), axes = Set<Int>(), sides = Set<Int>()
        let keys = ["PANEL", "SEPARATE", "NODTITLE", "NOSEPSUBTITLE", "SYMBOL", "NOBORDER", "ECOLOR",
                    "GRADIENT", "DIVERGING", "SEQUENTIAL", "TURBO", "INFERNO", "PLASMA", "MAGMA", "VIRIDIS",
                    "GMINIMUM", "GMAXIMUM", "AXLABEL", "ADISPLAY"] + WaferPlot.Statistic.allCases.map(\.rawValue)
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для WAFERPLOT.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  key == "AXLABEL" || key == "ADISPLAY" || seen.insert(key).inserted else { throw invalid }
            func number(_ argument: Token) throws -> Double {
                guard let value = try scalarArgument(argument, sheet: sheet), value.isFinite else { throw invalid }
                return value
            }
            switch key {
            case "PANEL", "SEPARATE":
                guard group == nil, args.count == 1 else { throw invalid }
                group = try column(args[0], in: sheet)
                options.panels = key == "PANEL"
            case "SYMBOL", "GRADIENT", "NODTITLE", "NOSEPSUBTITLE":
                guard args.isEmpty else { throw invalid }
                if key == "NODTITLE" { options.defaultTitle = false }
                if key == "NOSEPSUBTITLE" { options.panelSubtitle = false }
            case "NOBORDER", "ECOLOR":
                guard seen.contains("SYMBOL"), !(seen.contains("NOBORDER") && seen.contains("ECOLOR")) else { throw invalid }
                if key == "NOBORDER" {
                    guard args.isEmpty else { throw invalid }
                } else {
                    guard args.count == 1, let code = Int(exactly: try number(args[0])), (0...129).contains(code) else { throw invalid }
                    options.border = code
                }
            case "DIVERGING", "SEQUENTIAL", "TURBO", "INFERNO", "PLASMA", "MAGMA", "VIRIDIS":
                guard seen.contains("GRADIENT"), palette == nil else { throw invalid }
                if key == "DIVERGING" {
                    guard args.count <= 1 else { throw invalid }
                    palette = .diverging
                    options.center = try args.first.map(number)
                } else if key == "SEQUENTIAL" {
                    guard args.count <= 1 else { throw invalid }
                    let sign = try args.first.map(number) ?? 1
                    guard sign == 1 || sign == -1 else { throw invalid }
                    palette = sign == 1 ? .ascending : .descending
                } else {
                    guard args.isEmpty else { throw invalid }
                    palette = WaferPlot.Gradient(rawValue: key)
                }
            case "GMINIMUM", "GMAXIMUM":
                guard seen.contains("GRADIENT"), args.count == 1 else { throw invalid }
                let value = try number(args[0])
                if key == "GMINIMUM" { options.minimum = value } else { options.maximum = value }
            case "AXLABEL":
                guard (1...2).contains(args.count), let chosen = Int(exactly: try number(args[0])),
                      (1...2).contains(chosen), axes.insert(chosen).inserted else { throw invalid }
                axis = chosen
                if let label = args.dropFirst().first {
                    let value: String
                    if label.quotedTextValue { value = label.value }
                    else {
                        let text = try column(label, in: sheet)
                        guard text.kind == .text, let first = text.values.first(where: { $0 != .missing }) else { throw invalid }
                        value = first.text
                    }
                    if chosen == 1 { options.xLabel = value } else { options.yLabel = value }
                }
            case "ADISPLAY":
                guard let axis, sides.insert(axis).inserted, args.count == 1,
                      let value = Int(exactly: try number(args[0])), let side = WaferPlot.AxisSide(rawValue: value) else { throw invalid }
                if axis == 1 { options.xSide = side } else { options.ySide = side }
            default:
                guard let function = WaferPlot.Statistic(rawValue: key), statistic == nil else { throw invalid }
                statistic = function
                switch function {
                case .percentile:
                    guard args.count == 1 else { throw invalid }
                    options.percentile = try number(args[0])
                case .between:
                    guard args.count == 2 else { throw invalid }
                    options.first = try number(args[0])
                    options.second = try number(args[1])
                case .equal:
                    guard !args.isEmpty else { throw invalid }
                    options.equality = try args.map(number)
                default:
                    guard args.isEmpty else { throw invalid }
                }
            }
        }
        guard let statistic else { throw SigmaError.invalid("Укажите один показатель Wafer Plot, например FMEAN.") }
        options.statistic = statistic
        options.gradient = palette ?? .diverging
        return try WaferPlot.reports(in: sheet, response: inputs[0], x: inputs[2], y: inputs[1], group: group, options: options,
                                     command: command.text, cancellation: cancellation)
    }

    private static func variabilityCharts(_ command: Command, multiVari: Bool, arguments: [Token], sheet: Worksheet,
                                          cancellation: () throws -> Void) throws -> [AnalysisRun] {
        guard arguments.isEmpty else { throw SigmaError.invalid("Укажите отклик в RESPONSE и факторы в FACTORS.") }
        var responses: [Column] = [], factors: [Column] = [], by: [Column] = []
        var seed: Int?, chartTitle: String?
        var flags = Set<String>()
        let keys = multiVari ? ["RESPONSE","FACTORS","DATAON","MUAON","MUBON","MUCON","TITLE"] : ["RESPONSE", "FACTORS", "SEPARATE", "INDT", "DATAON", "JITTER", "BASE", "RANGE", "BOXPLOT",
                    "CELLON", "OMEAN", "GSTD", "SMEAN", "LOGS", "SAME", "NODTITLE", "IGRAPH"]
            + VariabilityChart.factorMeanCommands
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(command.main.verb).")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  flags.insert(key).inserted else { throw invalid }
            switch key {
            case "RESPONSE", "FACTORS", "SEPARATE":
                let columns = try expandColumns(args).map { try column($0, in: sheet) }
                guard !columns.isEmpty else { throw invalid }
                if key == "RESPONSE" { responses = columns }
                if key == "FACTORS" { factors = columns }
                if key == "SEPARATE" { by = columns }
            case "TITLE":
                guard args.count == 1, args[0].quoted else { throw invalid }
                chartTitle = args[0].value
            case "BASE":
                guard args.count == 1, let number = try scalarArgument(args[0], sheet: sheet),
                      let value = Int(exactly: number), (1...Int(Int32.max)).contains(value) else { throw invalid }
                seed = value
            default:
                guard args.isEmpty else { throw invalid }
            }
        }
        if multiVari {
            guard !responses.isEmpty, (1...4).contains(factors.count) else {
                throw SigmaError.invalid("Укажите отклик и от одного до четырёх факторов.")
            }
            var settings = VariabilityChart.Settings(flags: flags)
            settings.multiVari = true
            return try VariabilityChart.reports(responses: responses, factors: Array(factors.reversed()), by: [],
                settings: settings, jitterSeed: nil, sheet: sheet, command: command.text, chartTitle: chartTitle, cancellation: cancellation)
        }
        let settings = VariabilityChart.Settings(flags: flags)
        guard !responses.isEmpty, (1...8).contains(factors.count),
              !(flags.contains("RANGE") && flags.contains("BOXPLOT")),
              !settings.jitter || settings.points, seed == nil || settings.jitter,
              !settings.deviationMean || settings.deviations,
              settings.allByCombinations || by.count > 1,
              settings.factorMeans.allSatisfy({ $0 < factors.count - 1 }) else {
            throw SigmaError.invalid("Проверьте отклики, факторы и сочетание параметров NMVARCHART.")
        }
        return try VariabilityChart.reports(responses: responses, factors: factors, by: by, settings: settings,
                                            jitterSeed: seed, sheet: sheet, command: command.text, cancellation: cancellation)
    }

    private static func parallelCoordinates(_ command: Command, arguments: [Token], sheet: Worksheet,
                                            cancellation: () throws -> Void) throws -> AnalysisRun {
        let axes = try expandColumns(arguments).map { try column($0, in: sheet) }
        var labels: Column?, group: Column?, mean = false
        var panels: [Column] = [], scale: ParallelCoordinates.Scale?
        var seen = Set<String>()
        let keys = ["RLABEL", "GROUP", "MEAN", "MULTIPLE", "INDEPENDENT", "SCALE", "MINMAX", "STANDARD", "SHARED", "SORT"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для PARPLOT.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw invalid }
            switch key {
            case "RLABEL", "GROUP", "MEAN":
                guard args.count == 1 else { throw invalid }
                let selected = try column(args[0], in: sheet)
                if key == "RLABEL" {
                    guard !mean else { throw invalid }
                    labels = selected
                } else {
                    guard group == nil, key != "MEAN" || labels == nil else { throw invalid }
                    mean = key == "MEAN"
                    group = selected
                }
            case "MULTIPLE":
                panels = try expandColumns(args).map { try column($0, in: sheet) }
                guard !panels.isEmpty else { throw invalid }
            case "INDEPENDENT":
                guard args.isEmpty, !panels.isEmpty else { throw invalid }
            case "SCALE":
                guard args.count == 1, try scalarArgument(args[0], sheet: sheet) == 2 else { throw invalid }
            case "SORT":
                guard args.isEmpty else { throw invalid }
            default:
                guard args.isEmpty, seen.contains("SCALE"), scale == nil,
                      let choice = ParallelCoordinates.Scale(rawValue: key) else { throw invalid }
                scale = choice
            }
        }
        let reports = try ParallelCoordinates.tables(inputs: axes, labels: labels, group: group, mean: mean,
                                                      panels: panels, independent: seen.contains("INDEPENDENT"),
                                                      scale: scale ?? .minmax, sort: seen.contains("SORT"),
                                                      cancellation: cancellation)
        let sources = (axes + [labels, group].compactMap { $0 } + panels).reduce(into: [Column]()) { list, column in
            if !list.contains(where: { $0.id == column.id }) { list.append(column) }
        }
        guard !reports.isEmpty else { throw SigmaError.invalid("В выбранных строках PARPLOT нет профилей.") }
        var run = AnalysisRun(title: ParallelCoordinates.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), metrics: [])
        run.minitabSourceColumns = sources.map(\.id)
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        run.minitabTables = reports
        return run
    }

    private static func correlation(_ command: Command, variables: [Token], sheet: inout Worksheet,
                                    cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let revision = sheet.dataRevision
        let inputs = try variables.map { try column($0, in: sheet) }
        let count = inputs.count
        guard count >= 2, inputs.allSatisfy({ $0.kind == .numeric }), Set(inputs.map(\.id)).count == count else {
            throw SigmaError.invalid("Для CORRELATION выберите не менее двух разных числовых столбцов.")
        }
        guard count <= WorkbookReading.maxCells / count else { throw Statistics.rangeError }

        let invalid = SigmaError.invalid("Проверьте параметры и матрицы назначения CORRELATION.")
        var options = Set<String>()
        var level = 0.95
        var layout: CorrelationMatrixPlot.Layout?
        var annotation: CorrelationMatrixPlot.Annotation?
        var storage: [(Int, KeyPath<CorrelationAnalysis.Pair, Double?>)] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let key = clause.verb
            let arguments = clause.tokens.dropFirst()
            guard options.insert(key).inserted else { throw invalid }
            switch key {
            case "LL", "UR", "FULL":
                guard arguments.isEmpty, layout == nil else { throw invalid }
                layout = CorrelationMatrixPlot.Layout(rawValue: key)
            case "R", "RPVALUES", "RCIS", "NOSTATS":
                guard arguments.isEmpty, annotation == nil else { throw invalid }
                annotation = CorrelationMatrixPlot.Annotation(rawValue: key)
            case "PEARSON", "SPEARMAN", "NODEFAULT", "TMETHOD", "TCORRELATION", "TPCORRELATION", "GMPLOT":
                guard arguments.isEmpty else { throw invalid }
            case "CONFIDENCE":
                guard arguments.count == 1, let argument = arguments.first,
                      let value = try scalarArgument(argument, sheet: sheet) else { throw invalid }
                level = value / 100
                guard (0..<1).contains(level), level > 0 else { throw invalid }
            case "SCORRELATION", "SPVALUES", "SCIS":
                let ids = try arguments.compactMap { try matrixNumber($0, in: sheet) }
                guard ids.count == arguments.count, ids.count == (key == "SCIS" ? 2 : 1) else { throw invalid }
                if key == "SCIS" {
                    storage.append((ids[0], \.lower))
                    storage.append((ids[1], \.upper))
                } else {
                    storage.append((ids[0], key == "SCORRELATION" ? \.coefficient : \.probability))
                }
            default:
                throw SigmaError.invalid("Неизвестная подкоманда CORRELATION: \(key).")
            }
        }
        guard !options.isSuperset(of: ["PEARSON", "SPEARMAN"]), Set(storage.map { $0.0 }).count == storage.count else { throw invalid }
        let showDefaults = !options.contains("NODEFAULT")
        let showMatrix = showDefaults || options.contains("TCORRELATION")
        let showPairs = options.contains("TPCORRELATION")
        if options.contains("GMPLOT"), count > 20 {
            throw SigmaError.invalid("Для матрицы диаграмм выберите до 20 переменных.")
        }
        let showPlot = count <= 20 && (showDefaults || options.contains("GMPLOT"))
        guard showPlot || (layout == nil && annotation == nil) else { throw invalid }
        if showPairs, count * (count - 1) / 2 > WorkbookReading.maxCells / 7 { throw Statistics.rangeError }

        let spearman = options.contains("SPEARMAN")
        let quantile = -Statistics.normalQuantile((1 - level) / 2)
        var matrixRows: [[Cell]] = []
        var pairRows: [[Cell]] = []
        var plotStatistics: [[Cell]] = []
        var saved = storage.map { _ in Array(repeating: Array<Double?>(repeating: nil, count: count), count: count) }
        let names = inputs.map(\.name)
        for row in inputs.indices {
            var matrixRow: [Cell] = [.text(names[row])]
            for column in 0..<row {
                let pair = try CorrelationAnalysis.calculate(inputs[row], inputs[column], spearman: spearman,
                                                             quantile: quantile, cancellation: cancellation)
                let coefficient = pair.coefficient.map(Cell.number) ?? .missing
                if showMatrix { matrixRow.append(coefficient) }
                if showPairs || showPlot {
                    let statistics = [coefficient, pair.lower.map(Cell.number) ?? .missing,
                                      pair.upper.map(Cell.number) ?? .missing, pair.probability.map(Cell.number) ?? .missing]
                    if showPairs {
                        pairRows.append([.text(names[row]), .text(names[column]), .number(Double(pair.count))] + statistics)
                    }
                    if showPlot { plotStatistics.append(statistics) }
                }
                for (index, entry) in storage.enumerated() {
                    let value = pair[keyPath: entry.1]
                    saved[index][row][column] = value
                    saved[index][column][row] = value
                }
            }
            if showMatrix, row > 0 {
                matrixRow += Array(repeating: .missing, count: count - row - 1)
                matrixRows.append(matrixRow)
            }
        }
        for (index, entry) in storage.enumerated() {
            if entry.1 == \.coefficient {
                for (column, input) in inputs.enumerated() {
                    let values = input.values.lazy.compactMap(\.number)
                    if let first = values.first, values.contains(where: { $0 != first }) {
                        saved[index][column][column] = 1
                    }
                }
            }
            sheet.setMatrix(saved[index], id: entry.0)
        }

        let method = spearman ? "Спирмен" : "Пирсон"
        let confidenceLabel = level.formatted(.percent.precision(.fractionLength(0...4)))
        var tables: [MinitabProjectTable] = []
        if showDefaults || options.contains("TMETHOD") {
            tables.append(.init(section: "Метод", title: nil, headers: ["Параметр", "Значение"],
                                rows: [[.text("Коэффициент"), .text(method)], [.text("Доверие"), .text(confidenceLabel)]]))
        }
        if showMatrix {
            tables.append(.init(section: "Матрица корреляций", title: nil, headers: ["Переменная"] + Array(names.dropLast()),
                                rows: matrixRows))
        }
        if showPairs {
            tables.append(.init(section: "Попарные корреляции", title: nil,
                                headers: ["Переменная 1", "Переменная 2", "N", "Корреляция", "Нижняя граница", "Верхняя граница", "p-value"],
                                rows: pairRows))
        }
        if showPlot {
            tables += CorrelationMatrixPlot.tables(columns: inputs, layout: layout ?? .LL,
                                                    annotation: annotation ?? .RCIS, statistics: plotStatistics)
        }
        guard !tables.isEmpty else { return [] }
        var run = AnalysisRun(title: "Корреляция", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: revision, inputs: names,
                              parameters: [method, "Доверие " + confidenceLabel], metrics: [])
        run.minitabTables = tables
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        run.minitabSourceColumns = inputs.map(\.id)
        return [run]
    }

    private static func covariance(_ command: Command, variables: [Token], sheet: inout Worksheet,
                                   cancellation: () throws -> Void) throws -> [AnalysisRun] {
        guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
            throw SigmaError.invalid("Команда COVARIANCE принимает столбцы и необязательную матрицу назначения.")
        }
        let target = try variables.last.flatMap { try matrixNumber($0, in: sheet) }
        let inputs = try (target == nil ? variables[...] : variables.dropLast()).map { try column($0, in: sheet) }
        let count = inputs.count
        guard count >= 2, inputs.allSatisfy({ $0.kind == .numeric }), Set(inputs.map(\.id)).count == count else {
            throw SigmaError.invalid("Для COVARIANCE выберите не менее двух разных числовых столбцов.")
        }
        guard count <= WorkbookReading.maxCells / (count + 1) else { throw Statistics.rangeError }

        var matrix = Array(repeating: Array<Double?>(repeating: nil, count: count), count: count)
        let lengths = inputs.map(\.dataRowCount)
        for row in inputs.indices {
            for column in 0...row {
                if count == 2, target == nil, row == column { continue }
                var n = 0
                var originX = 0.0, originY = 0.0, meanX = 0.0, meanY = 0.0, sum = 0.0
                for index in 0..<min(lengths[row], lengths[column]) {
                    if index.isMultiple(of: 1024) { try cancellation() }
                    guard let x = inputs[row].values[index].number, let y = inputs[column].values[index].number else { continue }
                    if n == 0 { originX = x; originY = y }
                    n += 1
                    let dx = x - originX - meanX
                    let dy = y - originY - meanY
                    meanX += dx / Double(n)
                    meanY += dy / Double(n)
                    sum += dx * (y - originY - meanY)
                }
                if n > 1 {
                    let value = sum / Double(n - 1)
                    guard value.isFinite else { throw Statistics.rangeError }
                    matrix[row][column] = value
                    matrix[column][row] = value
                }
            }
        }
        if let target {
            sheet.setMatrix(matrix, id: target)
            return []
        }
        let names = inputs.map(\.name)
        let table: MinitabProjectTable
        if count == 2 {
            table = .init(section: nil, title: nil, headers: ["Ковариация"],
                          rows: [[matrix[1][0].map(Cell.number) ?? .missing]])
        } else {
            let rows = inputs.indices.map { row in
                [Cell.text(names[row])] + inputs.indices.map { column in
                    column > row ? .missing : (matrix[row][column].map(Cell.number) ?? .missing)
                }
            }
            table = .init(section: nil, title: nil, headers: ["Переменная"] + names, rows: rows)
        }
        var run = AnalysisRun(title: "Ковариация", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: names, parameters: [], metrics: [])
        run.minitabTables = [table]
        run.minitabCommandLines = [command.text]
        run.minitabSourceColumns = inputs.map(\.id)
        return [run]
    }

    private static func crossTabulation(_ command: Command, arguments: [Token], sheet: Worksheet,
                                        cancellation: () throws -> Void) throws -> AnalysisRun {
        let statistics = CrossTabulation.Display.allCases
        let keywords = statistics.map(\.rawValue) + ["UNSTACKED", "FREQUENCIES", "RLEVELS", "CNAME", "LAYOUT", "CHISQUARE", "NOALL"]
        var used = Set<String>()
        var summary: [Column]?, rowLabels: Column?, frequency: Column?, columnHeading: String?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для XTABS.")
            guard !clause.tokens[0].quoted,
                  let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            switch key {
            case "UNSTACKED":
                summary = try expandColumns(args).map { try column($0, in: sheet) }
            case "FREQUENCIES", "RLEVELS":
                guard args.count == 1 else { throw error }
                let input = try column(args[0], in: sheet)
                if key == "FREQUENCIES" { frequency = input } else { rowLabels = input }
            case "CNAME":
                guard args.count == 1, args[0].quoted, !args[0].value.isEmpty else { throw error }
                columnHeading = args[0].value
            case "LAYOUT":
                guard args.count == 2, try args.allSatisfy({ try seriesInteger($0, sheet: sheet) == 1 }) else { throw error }
            default:
                guard args.isEmpty else { throw error }
            }
        }
        let source: [Column], rowHeading: String
        let input: CorrespondenceAnalysis.Table
        if let summary {
            guard arguments.isEmpty, summary.count >= 2, frequency == nil else {
                throw SigmaError.invalid("Для сводной таблицы XTABS укажите от двух столбцов частот в UNSTACKED.")
            }
            input = try .contingency(summary, rowNames: rowLabels)
            rowHeading = rowLabels?.name ?? "Строка"
            source = summary + [rowLabels].compactMap { $0 }
        } else {
            let categorical = try expandColumns(arguments).map { try column($0, in: sheet) }
            guard categorical.count == 2, rowLabels == nil else {
                throw SigmaError.invalid("Для XTABS укажите столбец строк и столбец категорий.")
            }
            input = try CrossTabulation.categories(categorical[0], categorical[1], frequency: frequency, cancellation: cancellation)
            rowHeading = categorical[0].name
            if columnHeading == nil { columnHeading = categorical[1].name }
            source = categorical + [frequency].compactMap { $0 }
        }
        let display = statistics.filter { used.contains($0.rawValue) }
        var run = AnalysisRun(title: CrossTabulation.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: source.map(\.name), parameters: [], metrics: [])
        run.minitabTables = try CrossTabulation.tables(input, rowHeading: rowHeading, columnHeading: columnHeading,
            display: display.isEmpty ? [.counts] : display, test: used.contains("CHISQUARE"), margins: !used.contains("NOALL"),
            cancellation: cancellation)
        run.minitabSourceColumns = source.map(\.id)
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return run
    }

    private static func tally(_ command: Command, arguments: [Token], sheet: inout Worksheet,
                              cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let inputs = try expandColumns(arguments).map { try column($0, in: sheet) }
        guard !inputs.isEmpty else { throw SigmaError.invalid("Для TALLY укажите хотя бы один столбец.") }
        let all = ["Count", "Percent", "CumCnt", "CumPct"]
        var statistics: [String] = [], destinations: [Token]?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            if clause.verb == "STORE", destinations == nil, !args.isEmpty {
                destinations = try expandColumns(args)
                continue
            }
            let selected: [String]
            switch clause.verb {
            case "ALL": selected = all
            case "COUNT", "COUNTS": selected = ["Count"]
            case "PERCENT", "PERCENTS": selected = ["Percent"]
            case "CUMCOUNT", "CUMCOUNTS": selected = ["CumCnt"]
            case "CUMPERCENT", "CUMPERCENTS": selected = ["CumPct"]
            default: throw SigmaError.invalid("Проверьте подкоманду " + clause.verb + " для TALLY.")
            }
            guard args.isEmpty, Set(selected).isDisjoint(with: statistics) else {
                throw SigmaError.invalid("Проверьте выбор статистик TALLY.")
            }
            statistics += selected
        }
        if statistics.isEmpty { statistics = ["Count"] }
        if let destinations, destinations.count != inputs.count * (statistics.count + 1) {
            throw SigmaError.invalid("Для STORE укажите столбец категорий и столбец на каждую статистику каждой переменной.")
        }
        var run = AnalysisRun(title: "Таблица частот", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: inputs.map(\.name), parameters: [], metrics: [])
        var tables: [MinitabProjectTable] = [], output: [Column] = []
        for input in inputs {
            var counts: [Cell: Int] = [:], total = 0
            for (index, value) in input.values.prefix(input.dataRowCount).enumerated() {
                if index.isMultiple(of: 1024) { try cancellation() }
                if value != .missing && value != .text("") {
                    counts[value, default: 0] += 1
                    total += 1
                }
            }
            var remaining = Set(counts.keys)
            let ordered = (input.levelOrder ?? []).filter { remaining.remove($0) != nil }
            let levels = ordered + remaining.sorted(by: Cell.levelPrecedes)
            var rows: [[Cell]] = [], cumulative = 0
            let headers = [input.name] + statistics
            for level in levels {
                let count = counts[level, default: 0]
                cumulative += count
                rows.append([level] + statistics.map { statistic in
                    let value = Double((statistic == "CumPct" || statistic == "CumCnt") ? cumulative : count)
                    return .number((statistic == "Percent" || statistic == "CumPct") ? 100 * value / Double(total) : value)
                })
            }
            if destinations != nil {
                for (index, header) in headers.enumerated() {
                    output.append(Column(id: "", name: header, kind: index == 0 ? input.kind : .numeric,
                                         values: rows.map { $0[index] }, storedRowCount: rows.count,
                                         dateDisplay: index == 0 ? input.dateDisplay : nil))
                }
            }
            let padding = Array(repeating: Cell.missing, count: statistics.count - 1)
            rows.append([.text("N="), .number(Double(total))] + padding)
            if input.dataRowCount > total {
                rows.append([.text("N*="), .number(Double(input.dataRowCount - total))] + padding)
            }
            tables.append(MinitabProjectTable(section: nil, title: input.name, headers: headers, rows: rows))
        }
        run.minitabTables = tables
        run.minitabSourceColumns = inputs.map(\.id)
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        guard let destinations else { return ([run], nil) }
        let height = output.map { $0.values.count }.max() ?? 0
        guard height <= WorkbookReading.maxCells / output.count else { throw Statistics.rangeError }
        for index in output.indices {
            output[index].values += Array(repeating: .missing, count: height - output[index].values.count)
        }
        let ids = try destinations.map { try destination($0, in: &sheet) }
        try sheet.storeAnalysisColumns(output, replacing: ids)
        return ([run], ids.last)
    }

    private static func probabilityPlots(_ command: Command, arguments: [Token], sheet: Worksheet,
                                         cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let responses = try expandColumns(arguments).map { try column($0, in: sheet) }
        let distributions = GroupedProbabilityPlot.Distribution.allCases.map(\.rawValue)
        let scales = NormalityTest.Scale.allCases.map(\.rawValue)
        let positions = ReliabilityDistributionID.Position.allCases
        let positionCommands = positions.map(\.command)
        let keys = distributions + scales + positionCommands + ["SYMBOL", "FITD", "CONFIDENCE", "NOCI", "OVERLAY", "TITLE", "WTITLE",
                                               "PTILES", "DVALUE", "PSHOW", "FREQUENCY", "UATHRESHOLD", "HPARAMETERS"]
        var used = Set<String>()
        var groups: [Column] = []
        var frequencies: [Column] = []
        var options = GroupedProbabilityPlot.Options()
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = Array(line.tokens.dropFirst())
            let error = AtLine(number: line.number, detail: "Проверьте подкоманду \(line.verb) для PPLOT.")
            guard !line.tokens[0].quoted, let keyword = keys.first(where: { $0 == line.verb || $0.prefix(4) == line.verb }),
                  used.insert(keyword).inserted else { throw error }
            if let distribution = GroupedProbabilityPlot.Distribution(rawValue: keyword) {
                guard args.isEmpty, used.intersection(distributions).count == 1 else { throw error }
                options.distribution = distribution
            } else if let scale = NormalityTest.Scale(rawValue: keyword) {
                guard args.isEmpty, used.intersection(scales).count == 1 else { throw error }
                options.scale = scale
            } else if let position = positions.first(where: { $0.command == keyword }) {
                guard args.isEmpty, used.intersection(positionCommands).count == 1 else { throw error }
                options.position = position
            } else {
                switch keyword {
                case "SYMBOL", "FITD":
                    let selected = try expandColumns(args).map { try column($0, in: sheet) }
                    guard selected.count <= 3,
                          selected.isEmpty || groups.isEmpty || selected.map(\.id) == groups.map(\.id) else { throw error }
                    if !selected.isEmpty { groups = selected }
                case "CONFIDENCE":
                    guard args.count == 1, let level = try scalarArgument(args[0], sheet: sheet), level > 0, level < 100 else { throw error }
                    options.confidence = level / 100
                case "NOCI":
                    guard args.isEmpty else { throw error }
                case "OVERLAY":
                    guard args.isEmpty else { throw error }
                    options.overlay = true
                case "UATHRESHOLD":
                    guard args.isEmpty else { throw error }
                    options.unadjustedX = true
                case "HPARAMETERS":
                    guard (1...3).contains(args.count) else { throw error }
                    options.historical = try args.map { token in
                        if token.value == "*" { return nil }
                        guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                        return value
                    }
                case "PTILES":
                    guard (1...GroupedProbabilityPlot.maxPercentiles).contains(args.count) else { throw error }
                    options.percentileValues = try args.map { token in
                        guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw error }
                        return value
                    }
                case "DVALUE":
                    guard args.isEmpty, !options.percentileValues.isEmpty else { throw error }
                    options.percentilesAreMeasurements = true
                case "PSHOW":
                    guard args.count == 1, !options.percentileValues.isEmpty,
                          let value = try scalarArgument(args[0], sheet: sheet), let style = Int(exactly: value),
                          let labels = GroupedProbabilityPlot.PercentileLabels(rawValue: style) else { throw error }
                    options.percentileLabels = labels
                case "FREQUENCY":
                    frequencies = try expandColumns(args).map { try column($0, in: sheet) }
                    guard !frequencies.isEmpty, frequencies.count == 1 || frequencies.count == responses.count,
                          frequencies.allSatisfy({ $0.kind == .numeric }) else { throw error }
                case "TITLE", "WTITLE":
                    guard args.count == 1, args[0].quoted, !args[0].value.isEmpty else { throw error }
                    if keyword == "TITLE" { options.title = args[0].value } else { options.windowTitle = args[0].value }
                default: throw error
                }
            }
        }
        if used.contains("NOCI") { options.confidence = nil }
        return try GroupedProbabilityPlot.reports(in: sheet, responses: responses, by: groups, frequencies: frequencies, options: options,
                                                  command: command.text.components(separatedBy: .newlines),
                                                  cancellation: cancellation)
    }

    static func archivedProbabilityPlotInputCount(_ lines: [String]) -> Int? {
        let lines = lines.joined(separator: "\n").split(whereSeparator: \.isNewline)
        guard let main = lines.first.flatMap({ try? SessionSyntax.read($0, number: 1) }),
              ["PPLOT", "PPLO"].contains(main.verb), main.tokens.first?.quoted == false else { return nil }
        let overlay = lines.dropFirst().contains {
            guard let line = try? SessionSyntax.read($0, number: 1), line.tokens.first?.quoted == false else { return false }
            return ["OVERLAY", "OVER"].contains(line.verb)
        }
        if !overlay { return 1 }
        guard let inputs = try? expandColumns(Array(main.tokens.dropFirst())), !inputs.isEmpty else { return nil }
        return inputs.count
    }

    private static func outlierTest(_ command: Command, arguments: [Token], sheet: inout Worksheet,
                                    cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let input = try expandColumns(arguments).map { try column($0, in: sheet) }
        guard !input.isEmpty, input.allSatisfy({ $0.kind == .numeric }), Set(input.map(\.id)).count == input.count else {
            throw SigmaError.invalid("Для OUTLIER выберите один или несколько числовых столбцов.")
        }
        var by: [Column] = [], storage: [Token] = [], seen = Set<String>()
        var alpha = 0.05
        var alternative = Alternative.twoSided
        var method = OutlierTest.Method.grubbs
        let options = ["BY", "GRUBBS", "DIXON", "ALPHA", "ALTERNATIVE", "GOUTLIERPLOT",
                       "NODEFAULT", "TMETHOD", "TTEST", "TOUTLIER", "SINDICATOR"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для OUTLIER.")
            guard !clause.tokens[0].quoted,
                  let key = options.first(where: { $0 == clause.verb || String($0.prefix(4)) == clause.verb }),
                  seen.insert(key).inserted else { throw invalid }
            switch key {
            case "BY":
                by = try expandColumns(args).map { try column($0, in: sheet) }
                guard !by.isEmpty, Set(by.map(\.id)).count == by.count else { throw invalid }
            case "ALPHA":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), value > 0, value < 1 else { throw invalid }
                alpha = value
            case "ALTERNATIVE":
                guard args.count == 1 else { throw invalid }
                switch try scalarArgument(args[0], sheet: sheet) {
                case -1: alternative = .less
                case 0: alternative = .twoSided
                case 1: alternative = .greater
                default: throw invalid
                }
            case "SINDICATOR":
                storage = try expandColumns(args)
                guard storage.count == input.count else { throw invalid }
            case "DIXON":
                guard !seen.contains("GRUBBS"), args.count == 2,
                      let i = try scalarArgument(args[0], sheet: sheet).flatMap(Int.init(exactly:)),
                      let j = try scalarArgument(args[1], sheet: sheet).flatMap(Int.init(exactly:)),
                      (1...2).contains(i), (0...2).contains(j),
                      let parsed = OutlierTest.Method(rawValue: "r\(i)\(j)") else { throw invalid }
                method = parsed
            case "GRUBBS":
                guard !seen.contains("DIXON"), args.isEmpty else { throw invalid }
            default:
                guard args.isEmpty else { throw invalid }
            }
        }

        let label: String
        switch alternative {
        case .less: label = "Выбросом является наименьшее значение"
        case .greater: label = "Выбросом является наибольшее значение"
        case .twoSided: label = "Выбросом является наименьшее или наибольшее значение"
        }
        let parameters = [method.label, label, "α = \(Cell.number(alpha).text)"]
        let sources = input.map(\.id) + by.map(\.id)
        let showDefaults = !seen.contains("NODEFAULT")
        var resultRows: [[Cell]] = [], detectedRows: [[Cell]] = []
        var plots: [MinitabProjectTable] = [], indicators: [Column] = []
        var plotBudget = WorkbookReading.maxCells
        for column in input {
            try cancellation()
            var groups: [[Cell]: [OutlierTest.Observation]] = [:]
            let length = column.dataRowCount
            var flags = storage.isEmpty ? [] : [Cell](repeating: .number(0), count: length)
            for (row, cell) in column.values.prefix(length).enumerated() {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard let value = cell.number else { continue }
                let key = by.map { group in row < group.values.count ? group.values[row] : Cell.missing }
                guard !key.contains(.missing), !key.contains(.text("")) else { continue }
                groups[key, default: []].append(.init(index: row, value: value))
            }
            guard !groups.isEmpty else { throw SigmaError.invalid("В столбце «\(column.name)» нет наблюдений для проверки.") }
            for key in groups.keys.sorted(by: { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }) {
                guard let observations = groups[key] else { continue }
                let result = try OutlierTest.evaluate(observations, method: method, alternative: alternative,
                                                     cancellation: cancellation)
                let identity = [Cell.text(column.name)] + key
                let outlier = result.outlier(alpha: alpha)
                resultRows.append(identity + [Double(result.count), result.mean, result.deviation, result.minimum,
                                               result.maximum, result.statistic, result.p].map(Cell.number))
                if let outlier {
                    detectedRows.append(identity + [.number(Double(outlier.index + 1)), .number(outlier.value)])
                    if !storage.isEmpty { flags[outlier.index] = .number(1) }
                }
                if seen.contains("GOUTLIERPLOT") {
                    plotBudget -= observations.count * OutlierTest.graphHeaders.count
                    guard plotBudget >= 0 else { throw Statistics.rangeError }
                    let title = ([column.name] + zip(by, key).map { $0.0.displayText(for: $0.1) }).joined(separator: " · ")
                    let rows = observations.map {
                        [Cell.number(Double($0.index + 1)), .number($0.value), .number($0.index == outlier?.index ? 1 : 0)]
                    }
                    plots.append(.init(section: OutlierTest.graphSection, title: title,
                                       headers: OutlierTest.graphHeaders, rows: rows))
                }
            }
            if !storage.isEmpty {
                indicators.append(Column(id: "", name: "Outlier · " + column.name, kind: .numeric, values: flags))
            }
        }
        var tables: [MinitabProjectTable] = []
        let columns = ["Переменная"] + by.map(\.name)
        if showDefaults || seen.contains("TMETHOD") {
            tables.append(.init(section: nil, title: "Метод", headers: ["Параметр", "Значение"], rows: [
                [.text("Нулевая гипотеза"), .text("Все наблюдения принадлежат одной нормальной совокупности")],
                [.text("Альтернативная гипотеза"), .text(label)],
                [.text("Уровень значимости"), .text(Cell.number(alpha).text)]
            ]))
        }
        if showDefaults || seen.contains("TTEST") {
            tables.append(.init(section: nil, title: method.label,
                                headers: columns + ["N", "Среднее", "Стандартное отклонение", "Минимум", "Максимум", method.rawValue, "p-value"],
                                rows: resultRows))
        }
        if (showDefaults || seen.contains("TOUTLIER")), !detectedRows.isEmpty {
            tables.append(.init(section: nil, title: "Выбросы", headers: columns + ["Строка", "Значение"], rows: detectedRows))
        }
        try cancellation()
        let original = sheet
        let written = storage.isEmpty ? [] : try store(indicators, in: &sheet, at: storage[...])
        let sameInputs = Set(written).isDisjoint(with: sources)
        var report = AnalysisRun(title: OutlierTest.title, worksheet: original.name, worksheetID: original.id,
                                 worksheetRevision: sameInputs ? sheet.dataRevision : original.dataRevision,
                                 inputs: input.map(\.name) + by.map(\.name), parameters: parameters, metrics: [])
        report.minitabTables = tables + plots
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        report.minitabSourceColumns = sources
        return ([report], written.last)
    }

    private static func normality(_ command: Command, arguments: [Token], sheet: inout Worksheet,
                                  cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        guard arguments.count == 1 else { throw SigmaError.invalid("Для NORMTEST укажите один числовой столбец.") }
        let input = try column(arguments[0], in: sheet)
        var method: NormalityTest.Method = .andersonDarling
        var scale: NormalityTest.Scale = .percent
        var graphTitle: String?, outputTitle: String?, storage: Token?
        var percentiles: [Double] = [], labels = false
        var sources = [input.id], seen = Set<String>()
        let options = ["RJTEST", "KSTEST", "PERCENT", "PROBABILITY", "SCORES", "TITLE", "WTITLE", "SPVALUE", "PTILES", "DVALUE"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для NORMTEST.")
            guard !clause.tokens[0].quoted, let key = options.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            if let axis = NormalityTest.Scale(rawValue: key) {
                guard args.isEmpty, seen.isDisjoint(with: NormalityTest.Scale.allCases.map(\.rawValue).filter { $0 != key }) else { throw error }
                scale = axis
                continue
            }
            switch key {
            case "RJTEST", "KSTEST":
                guard args.isEmpty, method == .andersonDarling else { throw error }
                method = key == "RJTEST" ? .ryanJoiner : .kolmogorovSmirnov
            case "TITLE", "WTITLE":
                guard args.count == 1, args[0].quoted else { throw error }
                if key == "TITLE" { graphTitle = args[0].value } else { outputTitle = args[0].value }
            case "SPVALUE":
                guard args.count == 1 else { throw error }
                storage = args[0]
            case "PTILES":
                guard let first = args.first else { throw error }
                if args.count == 1, try scalarArgument(first, sheet: sheet) == nil {
                    let column = try column(first, in: sheet)
                    guard column.kind == .numeric else { throw error }
                    sources.append(column.id)
                    percentiles = column.sampleNumbers.compactMap { $0 }
                } else {
                    percentiles = try args.map { token in
                        guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                        return value
                    }
                }
            case "DVALUE":
                guard args.isEmpty else { throw error }
                labels = true
            default: throw error
            }
        }
        guard !labels || !percentiles.isEmpty else { throw SigmaError.invalid("Для DVALUE задайте процентили в PTILES.") }
        let probabilities = scale == .probability ? percentiles : percentiles.map { $0 / 100 }
        let result = try NormalityTest.fit(input, method: method, scale: scale, graphTitle: graphTitle,
                                           probabilities: probabilities, labelsReferenceValues: labels, cancellation: cancellation)
        var updated = sheet
        let last: String?
        if let storage {
            let column = Column(id: "", name: "PValue", kind: .numeric, values: [.number(result.plot.test.pValue)])
            last = try store([column], in: &updated, at: [storage][...]).last
        } else {
            last = nil
        }
        var run = AnalysisRun(title: outputTitle ?? NormalityTest.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sources.contains(last ?? "") ? sheet.dataRevision : updated.dataRevision,
                              inputs: [input.name], parameters: [], metrics: [])
        run.minitabTables = result.tables
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        run.minitabSourceColumns = sources
        sheet = updated
        return ([run], last)
    }

    private static func oneVariance(_ command: Command, arguments: [Token], sheet: Worksheet,
                                    cancellation: () throws -> Void) throws -> AnalysisRun {
        var options = OneVariance.Options()
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let key = String(clause.verb.prefix(4))
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для ONEV.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            func scalar() throws -> Double {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                return value
            }
            switch clause.verb {
            case "CONF", "CONFIDENCE": options.confidence = try scalar() / 100
            case "ALTE", "ALTERNATIVE":
                let direction = try scalar()
                guard [-1, 0, 1].contains(direction) else { throw error }
                options.alternative = direction == 0 ? .twoSided : (direction < 0 ? .less : .greater)
            case "STES", "STEST", "VTES", "VTEST":
                guard options.hypothesis == nil else { throw error }
                options.hypothesis = try .init(value: scalar(), usesStandardDeviation: key == "STES")
            case "STDE", "STDEV":
                guard args.isEmpty else { throw error }
                options.usesStandardDeviation = true
            default: throw error
            }
        }
        guard let first = arguments.first else {
            throw SigmaError.invalid("Для ONEV укажите числовые столбцы или объём и дисперсию выборки.")
        }
        let samples: [OneVariance.Sample]
        let ids: [String]
        if try scalarArgument(first, sheet: sheet) != nil {
            guard arguments.count == 2, let value = try scalarArgument(arguments[1], sheet: sheet), value >= 0 else {
                throw SigmaError.invalid("Укажите объём выборки и неотрицательное значение разброса.")
            }
            let count = try seriesInteger(first, sheet: sheet)
            let variance = options.usesStandardDeviation ? value * value : value
            samples = [.init(label: "Выборка", count: count, variance: variance)]
            ids = []
        } else {
            let columns = try expandColumns(arguments).map { try column($0, in: sheet) }
            samples = try columns.map { try OneVariance.Sample($0) }
            ids = columns.map(\.id)
        }
        return try OneVariance.report(samples, options: options, sheet: sheet, columns: ids,
                                      command: command.text.components(separatedBy: .newlines), cancellation: cancellation)
    }

    private static func oneProportion(_ command: Command, arguments: [Token], sheet: inout Worksheet,
                                      cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        var options = OneProportion.Options()
        var event: Cell?
        var selectedMethod: OneProportion.Method?
        var pValue: Token?
        var limits: [Token] = []
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let verb = clause.verb
            let key = String(verb.prefix(4))
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(verb) для PONE.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            if let method = OneProportion.Method.allCases.first(where: { $0.rawValue == verb || $0.rawValue.prefix(4) == verb }) {
                guard args.isEmpty, selectedMethod == nil else { throw error }
                selectedMethod = method
                options.method = method
                continue
            }
            func scalar() throws -> Double {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: source) else { throw error }
                return value
            }
            switch verb {
            case "EVENT", "EVEN":
                guard args.count == 1 else { throw error }
                if args[0].quoted { event = .text(args[0].value) }
                else { event = .number(try scalar()) }
            case "TEST": options.hypothesis = try scalar()
            case "CONF", "CONFIDENCE": options.confidence = try scalar() / 100
            case "ALTE", "ALTERNATIVE":
                let direction = try scalar()
                guard [-1, 0, 1].contains(direction) else { throw error }
                options.alternative = direction == 0 ? .twoSided : (direction < 0 ? .less : .greater)
            case "CCOR", "CCORRECTION", "CCORRRECTION":
                guard args.isEmpty else { throw error }
                options.continuityCorrection = true
            case "CTOL", "CTOLERANCE":
                let tolerance = try scalar()
                guard tolerance > 0 else { throw error }
                options.tolerance = tolerance
            case "ITER", "ITERATION":
                guard let iterations = Int(exactly: try scalar()), iterations >= 0 else { throw error }
                options.iterations = iterations
            case "SPVA", "SPVALUE":
                guard args.count == 1 else { throw error }
                pValue = args[0]
            case "SCON", "SCONF":
                guard (1...2).contains(args.count) else { throw error }
                limits = args
            default: throw error
            }
        }
        guard !options.continuityCorrection || options.method == .wilson,
              options.method == .blaker || (seen.isDisjoint(with: ["ITER", "CTOL"])) else {
            throw SigmaError.invalid("Параметры уточнения должны соответствовать выбранному методу PONE.")
        }
        guard limits.isEmpty || limits.count == (options.alternative == .twoSided ? 2 : 1) else {
            throw SigmaError.invalid("Укажите число столбцов SCONF по числу доверительных границ.")
        }
        guard pValue == nil || options.hypothesis != nil else {
            throw SigmaError.invalid("Для сохранения p-value задайте проверяемую долю подкомандой TEST.")
        }
        guard let first = arguments.first else { throw SigmaError.invalid("Для PONE укажите столбцы или числа испытаний и событий.") }
        let samples: [TwoProportions.Sample]
        let columnIDs: [String]
        if try scalarArgument(first, sheet: source) != nil {
            let trials = try seriesInteger(first, sheet: source)
            guard arguments.count >= 2, event == nil else {
                throw SigmaError.invalid("После числа испытаний укажите число событий для каждой выборки.")
            }
            samples = try arguments.dropFirst().enumerated().map { index, token in
                try .init(label: "Выборка \(index + 1)", trials: trials, events: seriesInteger(token, sheet: source))
            }
            columnIDs = []
        } else {
            let columns = try expandColumns(arguments).map { try column($0, in: source) }
            samples = try columns.map { try OneProportion.sample($0, event: event) }
            columnIDs = columns.map(\.id)
        }
        let results = try samples.map { try OneProportion.estimate($0, options: options, cancellation: cancellation) }
        var targets: [Token] = []
        var outputs: [Column] = []
        func append(_ token: Token, name: String, values: [Double?]) {
            targets.append(token)
            outputs.append(Column(id: "", name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing }))
        }
        if let pValue { append(pValue, name: "PValue", values: results.map(\.p)) }
        if let first = limits.first {
            if options.alternative == .less {
                append(first, name: "UpperCI", values: results.map(\.upper))
            } else {
                append(first, name: "LowerCI", values: results.map(\.lower))
                if limits.count == 2 { append(limits[1], name: "UpperCI", values: results.map(\.upper)) }
            }
        }
        var updated = sheet
        let last = try outputs.isEmpty ? nil : store(outputs, in: &updated, at: targets[...]).last
        sheet = updated
        let report = OneProportion.Estimate.report(results, options: options, sheet: source, columns: columnIDs,
                                                   command: command.text.components(separatedBy: .newlines))
        return ([report], last)
    }

    private static func proportionsTest(_ command: Command, arguments: [Token], sheet: inout Worksheet,
                                        cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        var options = TwoProportions.Options()
        var stacked = false
        var seen = Set<String>()
        var storage: [(name: String, token: Token, value: (TwoProportions.Result) -> Double?)] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let key = String(clause.verb.prefix(4))
            let arguments = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для PTWO.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            switch clause.verb {
            case "CONF", "CONFIDENCE":
                guard arguments.count == 1, let value = try scalarArgument(arguments[0], sheet: source) else { throw error }
                options.confidence = value / 100
            case "TEST":
                guard arguments.count == 1, let value = try scalarArgument(arguments[0], sheet: source) else { throw error }
                options.difference = value
            case "ALTE", "ALTERNATIVE":
                guard arguments.count == 1, let value = try scalarArgument(arguments[0], sheet: source),
                      [-1, 0, 1].contains(value) else { throw error }
                options.alternative = value == 0 ? .twoSided : (value < 0 ? .less : .greater)
            case "STAC", "STACKED":
                guard arguments.isEmpty else { throw error }
                stacked = true
            case "POOL", "POOLED":
                guard arguments.isEmpty else { throw error }
                options.pooled = true
            case "SPVA", "SPVALUE":
                guard arguments.count == 1 else { throw error }
                storage.append(("PValue", arguments[0], { $0.p }))
            case "SFIS", "SFISHER":
                guard arguments.count == 1 else { throw error }
                storage.append(("FisherP", arguments[0], { $0.fisherP }))
            case "SCON", "SCONF", "SCONFC":
                guard arguments.count == 2 else { throw error }
                storage += [("LowerCI", arguments[0], { $0.lower }), ("UpperCI", arguments[1], { $0.upper })]
            default: throw error
            }
        }
        let input: TwoProportions.Input
        switch arguments.count {
        case 2:
            let first = try column(arguments[0], in: source), second = try column(arguments[1], in: source)
            guard first.id != second.id else { throw SigmaError.invalid("Укажите два разных столбца.") }
            input = stacked ? .stacked(response: first, groups: second) : .separate(first, second)
        case 4 where !stacked:
            let counts = try arguments.map { try seriesInteger($0, sheet: source) }
            input = .summary(.init(label: "Выборка 1", trials: counts[0], events: counts[1]),
                             .init(label: "Выборка 2", trials: counts[2], events: counts[3]))
        default:
            throw SigmaError.invalid("Для PTWO укажите два столбца или два числа испытаний с соответствующими числами событий.")
        }
        let result = try TwoProportions.test(input, options: options, cancellation: cancellation)
        let outputs = storage.map {
            Column(id: "", name: $0.name, kind: .numeric, values: [$0.value(result).map(Cell.number) ?? .missing])
        }
        var destinationSheet = sheet
        let last = try outputs.isEmpty ? nil : store(outputs, in: &destinationSheet, at: storage.map(\.token)[...]).last
        sheet = destinationSheet
        return ([result.report(sheet: source, columns: input.columnIDs, command: command.text.components(separatedBy: .newlines))], last)
    }

    private static func oneSampleZ(_ command: Command, arguments: [Token], sheet: inout Worksheet,
                                   cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        var sigma: Double?
        var confidence = 0.95
        var alternative = Alternative.twoSided
        var hypothesis: Double?
        var graphKinds: Set<TTestPlots.Kind> = []
        var storage: [(title: String, destination: Token, value: KeyPath<OneSampleZ.Result, Double?>)] = []
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let key = String(clause.verb.prefix(4))
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для ONEZ.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            func scalar() throws -> Double {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: source) else { throw error }
                return value
            }
            switch clause.verb {
            case "SIGM", "SIGMA": sigma = try scalar()
            case "CONF", "CONFIDENCE": confidence = try scalar() / 100
            case "TEST": hypothesis = try scalar()
            case "ALTE", "ALTERNATIVE":
                let direction = try scalar()
                guard [-1, 0, 1].contains(direction) else { throw error }
                alternative = direction == 0 ? .twoSided : (direction < 0 ? .less : .greater)
            case "SPVA", "SPVALUE":
                guard args.count == 1 else { throw error }
                storage.append(("PValue", args[0], \.p))
            case "SCON", "SCONF":
                guard args.count == 2 else { throw error }
                storage += [("LowerCI", args[0], \.lower), ("UpperCI", args[1], \.upper)]
            default:
                guard args.isEmpty, let kind = TTestPlots.Kind.allCases.first(where: {
                    $0.rawValue == clause.verb || $0.rawValue.prefix(4) == clause.verb
                }) else { throw error }
                graphKinds.insert(kind)
            }
        }
        guard let sigma, sigma > 0, sigma.isFinite else { throw SigmaError.invalid("В ONEZ укажите положительное известное отклонение через SIGMA.") }
        guard confidence > 0, confidence < 1 else { throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.") }
        guard hypothesis != nil || !seen.contains("SPVA") else {
            throw SigmaError.invalid("Для сохранения p-value укажите проверяемое среднее в TEST.")
        }
        guard let first = arguments.first else {
            throw SigmaError.invalid("Для ONEZ укажите числовые столбцы или объём выборки и среднее.")
        }
        let options = OneSampleZ.Options(sigma: sigma, confidence: confidence, alternative: alternative, hypothesis: hypothesis)
        let lines = command.text.components(separatedBy: .newlines)
        var reports: [AnalysisRun] = []
        var results: [OneSampleZ.Result] = []
        if try scalarArgument(first, sheet: source) != nil {
            guard arguments.count == 2, let mean = try scalarArgument(arguments[1], sheet: source) else {
                throw SigmaError.invalid("Для сводного ввода задайте объём выборки и среднее.")
            }
            let count = try seriesInteger(first, sheet: source)
            let result = try OneSampleZ.estimate(count: count, mean: mean, stdev: nil, options: options)
            results.append(result)
            reports.append(result.report(options: options, sheet: source, column: nil, label: "Сводные данные",
                                         command: lines, plots: nil))
        } else {
            for column in try expandColumns(arguments).map({ try column($0, in: source) }) {
                try cancellation()
                guard column.kind == .numeric else { throw SigmaError.invalid("Для ONEZ нужен числовой столбец.") }
                let values = try Statistics.observations(column.sampleNumbers)
                let mean = try Statistics.center(values)
                let stdev = values.count > 1 ? try sqrt(Statistics.sampleVariance(values, center: mean)) : nil
                let result = try OneSampleZ.estimate(count: values.count, mean: mean, stdev: stdev, options: options)
                let plots = try TTestPlots.singleSample(kinds: graphKinds, label: column.name, values: values,
                                                       interval: (mean, result.lower, result.upper),
                                                       confidence: confidence, reference: hypothesis)
                results.append(result)
                reports.append(result.report(options: options, sheet: source, column: column.id, label: column.name,
                                             command: lines, plots: plots))
            }
        }
        try cancellation()
        let output = storage.map { field in
            Column(id: "", name: field.title, kind: .numeric,
                   values: results.map { $0[keyPath: field.value].map(Cell.number) ?? .missing })
        }
        let last = try output.isEmpty ? nil : store(output, in: &sheet, at: storage.map(\.destination)[...]).last
        return (reports, last)
    }

    private struct TTestCommandOptions {
        let arguments: [Token]
        let confidence: Double
        let hypothesis: Double?
        let alternative: Alternative
        let pooled: Bool
        let graphKinds: Set<TTestPlots.Kind>
        let storage: [(name: String, token: Token, value: (TTestResult) -> Double?)]
        let hasTest: Bool
        let parameters: [String]
    }

    private static func tTestOptions(_ command: Command, verb: Verb, arguments: [Token],
                                     scalar: (Token) throws -> Double?) throws -> TTestCommandOptions {
        let independent = verb == .twoT || verb == .separateT
        var arguments = arguments
        var level: Double?
        if independent, arguments.count == 3 || (verb == .twoT && arguments.count == 7),
           let first = arguments.first, let number = try scalar(first) {
            level = number
            arguments.removeFirst()
        }
        var hypothesis: Double?
        var alternative = Alternative.twoSided
        var pooled = false
        var graphKinds: Set<TTestPlots.Kind> = []
        var storage: [(name: String, token: Token, value: (TTestResult) -> Double?)] = []
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let key = String(clause.verb.prefix(4))
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте параметры подкоманды \(clause.verb) для \(verb.rawValue).")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            switch clause.verb {
            case "CONF", "CONFIDENCE":
                guard level == nil, args.count == 1, let value = try scalar(args[0]) else { throw error }
                level = value
            case "TEST":
                guard args.count == 1, let value = try scalar(args[0]) else { throw error }
                hypothesis = value
            case "ALTE", "ALTERNATIVE":
                guard args.count == 1, let value = try scalar(args[0]), [-1, 0, 1].contains(value) else { throw error }
                alternative = value == 0 ? .twoSided : (value < 0 ? .less : .greater)
            case "POOL", "POOLED":
                guard independent, args.isEmpty else { throw error }
                pooled = true
            case "SPVA", "SPVALUE":
                guard args.count == 1 else { throw error }
                storage.append(("PValue", args[0], { $0.p }))
            case "SCON", "SCONF":
                guard args.count == 2 else { throw error }
                storage += [("LowerCI", args[0], { $0.lower }), ("UpperCI", args[1], { $0.upper })]
            case "GHIS", "GHISTOGRAM":
                guard !independent, args.isEmpty else { throw error }
                graphKinds.insert(.histogram)
            case "GIND", "GINDPLOT":
                guard args.isEmpty else { throw error }
                graphKinds.insert(.individual)
            case "GBOX", "GBOXPLOT":
                guard args.isEmpty else { throw error }
                graphKinds.insert(.boxplot)
            default: throw error
            }
        }
        let percent = level ?? 95
        guard percent > 0, percent < 100 else { throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.") }
        let hasTest = hypothesis != nil || verb != .oneT
        if !hasTest, seen.contains("SPVA") {
            throw SigmaError.invalid("Для сохранения p-value укажите проверяемое среднее в TEST.")
        }
        let null = hypothesis ?? 0
        let parameter = verb == .oneT ? "μ" : "Δ"
        var parameters = hasTest ? ["H₀ \(parameter) = \(null)", "H₁ \(parameter) \(alternative.symbol) \(null)"] : []
        parameters.append("Доверие \(percent.formatted())%")
        if independent { parameters.append(pooled ? "Равные дисперсии" : "Метод Уэлча") }
        return TTestCommandOptions(arguments: arguments, confidence: percent / 100, hypothesis: hypothesis,
                                   alternative: alternative, pooled: pooled, graphKinds: graphKinds, storage: storage,
                                   hasTest: hasTest, parameters: parameters)
    }

    static func archivedTTestReport(_ lines: [String], kind: TTestReport, columns: [Column],
                                    plots: TTestPlots?, historical: Bool) -> (inputs: [String], parameters: [String])? {
        let commands = lines.joined(separator: "\n").split(whereSeparator: \.isNewline)
        guard (1...16).contains(commands.count),
              let parsed = try? commands.enumerated().map({ try SessionSyntax.read($0.element, number: $0.offset + 1) }),
              let main = parsed.first, main.tokens.first?.quoted == false else { return nil }
        let verb: Verb
        switch (kind, main.verb) {
        case (.one, "ONET"): verb = .oneT
        case (.paired, "PAIR"): verb = .pairT
        case (.independent, "TWOT"): verb = .twoT
        case (.independent, "TWOSAMPLE"), (.independent, "TWOS"): verb = .separateT
        default: return nil
        }
        let command = Command(main: main, subcommands: Array(parsed.dropFirst()))
        // The archived text identifies literal settings. Worksheet constants may have changed since execution.
        guard let options = try? tTestOptions(command, verb: verb, arguments: Array(main.tokens.dropFirst()), scalar: { token in
            if !token.quoted, token.value.range(of: #"^[Kk]\d+$"#, options: .regularExpression) != nil {
                throw WorkbookReading.archiveError
            }
            return token.number.flatMap { $0.isFinite ? $0 : nil }
        }) else { return nil }
        let inputs: [String]
        if [.paired, .one].contains(kind), columns.isEmpty, options.arguments.count == 3,
           let number = options.arguments.first?.number, let count = Int(exactly: number) {
            inputs = ["Сводные данные (N = \(count))"]
        } else if verb == .twoT, columns.isEmpty, options.arguments.count == 6,
                  let a = options.arguments[0].number.flatMap(Int.init(exactly:)),
                  let b = options.arguments[3].number.flatMap(Int.init(exactly:)) {
            inputs = ["Сводные данные (N₁ = \(a), N₂ = \(b))"]
        } else if verb == .twoT, columns.count == 2 {
            let group = columns[1]
            let names = plots?.samples.map(\.label) ?? (historical ? [] : tTestGroupLevels(Set(group.values), column: group).map(\.text))
            let label = "\(columns[0].name) · \(group.name)"
            inputs = names.count == 2 ? ["\(label): \(names[0]) − \(names[1])"] : [label]
        } else if verb == .twoT {
            inputs = plots?.samples.map(\.label) ?? []
        } else if kind == .one {
            inputs = plots?.samples.map(\.label) ?? columns.map(\.name)
        } else if let plots, kind == .paired {
            inputs = plots.samples.map(\.label)
        } else {
            let names = plots?.samples.map(\.label) ?? columns.map(\.name)
            inputs = names.count == 2 ? [names.joined(separator: " − ")] : []
        }
        return (inputs, options.parameters)
    }

    private static func tTestGroupLevels(_ observed: Set<Cell>, column: Column) -> [Cell] {
        let levels = observed.subtracting([.missing, .text("")]).sorted(by: Cell.levelPrecedes)
        guard levels.count == 2, let first = column.levelOrder?.first(where: levels.contains), first == levels[1] else {
            return levels
        }
        return Array(levels.reversed())
    }

    private static func tTest(_ command: Command, verb: Verb, arguments: [Token], sheet: inout Worksheet,
                              cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        let independent = verb == .twoT || verb == .separateT
        let paired = verb == .pairT
        let options = try tTestOptions(command, verb: verb, arguments: arguments) { try scalarArgument($0, sheet: source) }
        let arguments = options.arguments
        let confidence = options.confidence, null = options.hypothesis ?? 0
        let alternative = options.alternative, pooled = options.pooled, graphKinds = options.graphKinds, storage = options.storage
        let title: TTestReport = paired ? .paired : (independent ? .independent : .one)
        var results: [(result: TTestResult, inputs: [String], sourceIDs: [String], plots: TTestPlots?)] = []

        func summary(_ tokens: ArraySlice<Token>) throws -> (count: Int, mean: Double, stdev: Double) {
            let values = try tokens.compactMap { try scalarArgument($0, sheet: source) }
            guard values.count == 3, let count = Int(exactly: values[0]), count >= 2, values[2] >= 0 else {
                throw SigmaError.invalid("Для сводных данных укажите объём выборки от 2, среднее и неотрицательное стандартное отклонение.")
            }
            return (count, values[1], values[2])
        }

        var sampleLabels: [String] = []
        let summaryLength = verb == .twoT ? 6 : 3
        if verb != .separateT, let first = arguments.first, try scalarArgument(first, sheet: source) != nil {
            guard arguments.count == summaryLength else { throw SigmaError.invalid("Проверьте число показателей сводной выборки.") }
            let first = try summary(arguments.prefix(3))
            if independent {
                let second = try summary(arguments.suffix(3))
                let result = try Statistics.twoSample(first, second, null: null, equalVariance: pooled,
                                                      confidence: confidence, alternative: alternative)
                sampleLabels = ["1", "2"]
                results = [(result, ["Сводные данные (N₁ = \(first.count), N₂ = \(second.count))"], [], nil)]
            } else {
                let result = try Statistics.oneSample(first, null: null, confidence: confidence, alternative: alternative)
                results = [(result, ["Сводные данные (N = \(first.count))"], [], nil)]
            }
        } else {
            let tokens = try expandColumns(arguments)
            guard !tokens.isEmpty, verb == .oneT || tokens.count == 2 else {
                throw SigmaError.invalid("Проверьте число входных столбцов для \(verb.rawValue).")
            }
            let columns = try tokens.map { try column($0, in: source) }
            let first = columns[0]
            let numeric = verb == .twoT ? columns.prefix(1) : columns[...]
            guard numeric.allSatisfy({ $0.kind == .numeric }) else {
                throw SigmaError.invalid("Для t-теста нужен числовой столбец наблюдений.")
            }
            if verb == .oneT {
                for column in columns {
                    try cancellation()
                    let values = column.sampleNumbers
                    let result = try Statistics.oneSample(values, null: null,
                                                          confidence: confidence, alternative: alternative)
                    let plots = try TTestPlots.make(kinds: graphKinds, samples: [(column.name, values)],
                                                    confidence: confidence, alternative: alternative, result: result,
                                                    reference: options.hypothesis)
                    results.append((result, [column.name], [column.id], plots))
                }
            } else {
                let second = columns[1]
                let result: TTestResult
                let inputs: [String]
                let samples: [(label: String, values: [Double?])]
                if verb == .twoT {
                    let groups = Dictionary(grouping: zip(second.values, first.numbers).filter {
                        $0.0 != .missing && $0.0 != .text("")
                    }, by: { $0.0 })
                    guard groups.count == 2 else { throw SigmaError.invalid("Столбец групп должен содержать две группы.") }
                    let levels = tTestGroupLevels(Set(groups.keys), column: second)
                    let a = levels[0], b = levels[1]
                    let valuesA = groups[a, default: []].map { $0.1 }
                    let valuesB = groups[b, default: []].map { $0.1 }
                    result = try Statistics.twoSample(valuesA, valuesB, null: null, equalVariance: pooled,
                                                      confidence: confidence, alternative: alternative)
                    inputs = ["\(first.name) · \(second.name): \(a.text) − \(b.text)"]
                    samples = [(a.text, valuesA), (b.text, valuesB)]
                } else if paired {
                    let analysis = try Statistics.pairedAnalysis(first.numbers, second.numbers, null: null,
                                                                 confidence: confidence, alternative: alternative)
                    result = analysis.result
                    inputs = ["\(first.name) − \(second.name)"]
                    samples = [(inputs[0], analysis.differences)]
                } else {
                    let valuesA = first.sampleNumbers, valuesB = second.sampleNumbers
                    result = try Statistics.twoSample(valuesA, valuesB, null: null,
                                                      equalVariance: pooled, confidence: confidence, alternative: alternative)
                    inputs = ["\(first.name) − \(second.name)"]
                    samples = [(first.name, valuesA), (second.name, valuesB)]
                }
                let plots = try TTestPlots.make(kinds: graphKinds, samples: samples, confidence: confidence,
                                                alternative: alternative, result: result, reference: paired ? null : nil)
                sampleLabels = paired ? [first.name, second.name] : samples.map(\.label)
                results = [(result, inputs, [first.id, second.id], plots)]
            }
        }
        try cancellation()
        let columns = storage.map { output in
            Column(id: "", name: output.name, kind: .numeric,
                   values: results.map { output.value($0.result).map(Cell.number) ?? .missing })
        }
        let last = try columns.isEmpty ? nil : store(columns, in: &sheet, at: storage.map(\.token)[...]).last
        let reports = results.map { item in
            var report = AnalysisRun(title: title.rawValue, worksheet: source.name, worksheetID: source.id,
                                     worksheetRevision: source.dataRevision, inputs: item.inputs, parameters: options.parameters,
                                     metrics: item.result.metrics(paired: paired, hypothesisTest: options.hasTest))
            report.minitabCommandLines = command.text.components(separatedBy: .newlines)
            report.minitabSourceColumns = item.sourceIDs
            report.minitabTables = item.result.reportTables(sampleLabels: sampleLabels, paired: paired, confidence: confidence)
            report.tTestPlots = item.plots
            return report
        }
        return (reports, last)
    }

    private static func seriesInteger(_ token: Token, sheet: Worksheet) throws -> Int {
        guard let number = try scalarArgument(token, sheet: sheet), let value = Int(exactly: number) else {
            throw SigmaError.invalid("Введите целое число или числовую константу.")
        }
        return value
    }

    private static func dickeyFuller(_ command: Command, sheet: Worksheet,
                                    cancellation: () throws -> Void) throws -> AnalysisRun {
        guard command.main.tokens.count == 2 else { throw SigmaError.invalid("Для ADF укажите один числовой ряд.") }
        let source = try column(command.main.tokens[1], in: sheet)
        var settings = AugmentedDickeyFuller.Options()
        var used = Set<String>()
        let keys = ["MAXLAG", "AUTOLAG", "ATERMS", "SLEVEL", "TMETHOD", "TTEST", "GPLOT", "GDPLOT"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ADF.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            let args = clause.tokens.dropFirst()
            if ["TMETHOD", "TTEST", "GPLOT", "GDPLOT"].contains(key) {
                guard args.isEmpty else { throw error }
                continue
            }
            guard args.count == 1, let arg = args.first else { throw error }
            switch key {
            case "MAXLAG": settings.maximumLag = try seriesInteger(arg, sheet: sheet)
            case "AUTOLAG":
                guard let criterion = AugmentedDickeyFuller.Criterion(rawValue: try seriesInteger(arg, sheet: sheet)) else { throw error }
                settings.criterion = criterion
            case "ATERMS":
                guard let terms = AugmentedDickeyFuller.Terms(rawValue: try seriesInteger(arg, sheet: sheet)) else { throw error }
                settings.terms = terms
            case "SLEVEL":
                guard let alpha = try scalarArgument(arg, sheet: sheet) else { throw error }
                settings.significance = alpha
            default: throw error
            }
        }
        if used.contains("TMETHOD") || used.contains("TTEST") {
            settings.showMethod = used.contains("TMETHOD")
            settings.showTest = used.contains("TTEST")
        }
        if used.contains("GPLOT") || used.contains("GDPLOT") {
            settings.plots.removeAll()
            if used.contains("GPLOT") { settings.plots.insert(.original) }
            if used.contains("GDPLOT") { settings.plots.insert(.differenced) }
        }
        return try AugmentedDickeyFuller.test(source, options: settings, cancellation: cancellation).report(in: sheet)
    }

    private static func attributeCapability(_ command: Command, model: AttributeCapability.Model, sheet: inout Worksheet,
                                            cancellation: () throws -> Void)
        throws -> ([AttributeCapability.Result], GraphExport?, String?) {
        let arguments = command.main.tokens.dropFirst()
        guard arguments.count >= 2, let sizeToken = arguments.last else {
            throw SigmaError.invalid("Для \(model.rawValue) укажите столбцы количества и размер выборки.")
        }
        let counts = try expandColumns(Array(arguments.dropLast())).map { try column($0, in: sheet) }
        let sizes: AttributeCapability.Sizes
        if let constant = try scalarArgument(sizeToken, sheet: sheet) { sizes = .constant(constant) }
        else { sizes = .column(try column(sizeToken, in: sheet)) }
        let outputs = AttributeCapability.Output.available(for: model)
        let historicalKey = model == .binomial ? "P" : "MU"
        let keywords = [historicalKey, "TARGET", "TEST", "NOCHART", "TITLE", "WTITLE", "GSAVE", "PNGC", "RESOLUTION"]
            + outputs.map(\.rawValue)
        var writes: [(AttributeCapability.Output, Token)] = []
        var options = AttributeCapability.Options()
        var historical: [Double]?, targets: [Double]?, file: String?, dpi: Double?
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(model.rawValue).")
            guard !clause.tokens[0].quoted,
                  let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            switch key {
            case historicalKey, "TARGET":
                let values: [Double]
                if args.count == 1, let candidate = args.first, let list = try find(candidate, in: sheet) {
                    values = list.sampleNumbers.compactMap { $0 }
                    guard values.count == list.sampleNumbers.count else { throw error }
                } else {
                    values = try args.map { token in
                        guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                        return value
                    }
                }
                guard values.count == counts.count else { throw error }
                if key == "TARGET" { targets = values }
                else { historical = model == .binomial ? values.map { $0 > 1 ? $0 / 100 : $0 } : values }
            case "TEST":
                let tests = try args.map { try seriesInteger($0, sheet: sheet) }
                guard !tests.isEmpty, tests.allSatisfy({ (1...4).contains($0) }) else { throw error }
                options.tests = Set(tests)
            case "NOCHART", "PNGC":
                guard args.isEmpty else { throw error }
                if key == "NOCHART" { options.showGraphs = false }
            case "TITLE", "WTITLE", "GSAVE":
                guard args.count == 1, let token = args.first, token.quoted || key == "GSAVE" else { throw error }
                if key == "TITLE" { options.graphTitle = token.value }
                else if key == "WTITLE" { options.windowTitle = token.value }
                else {
                    let name: String
                    if token.quoted { name = token.value }
                    else {
                        guard let id = try SessionCalculator.constantID(token), let text = sheet.constants?[id]?.text else { throw error }
                        name = text
                    }
                    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          ["", "png"].contains((name as NSString).pathExtension.lowercased()) else { throw error }
                    file = name
                }
            case "RESOLUTION":
                guard args.count == 1, let resolution = try scalarArgument(args[0], sheet: sheet),
                      (36...600).contains(resolution) else { throw error }
                dpi = resolution
            default:
                guard args.count == 1, let output = AttributeCapability.Output(rawValue: key) else { throw error }
                writes.append((output, args[0]))
            }
        }
        if let file, !options.showGraphs || counts.count > 300 {
            throw SigmaError.invalid("Для GSAVE «\(file)» включите графики и укажите до 300 переменных.")
        }
        let results = try counts.enumerated().map { index, column in
            var config = options
            config.historicalRate = historical?[index]
            config.target = targets?[index] ?? 0
            return try AttributeCapability.fit(model, series: column, sizes: sizes, options: config, cancellation: cancellation)
        }
        let ids = try writes.map { try destination($0.1, in: &sheet) }
        if !ids.isEmpty { try sheet.storeAnalysisColumns(writes.map { $0.0.column(results) }, replacing: ids) }
        let export = file.map { GraphExport(path: $0, plot: .attributeCapability(results, dpi: dpi)) }
        return (results, export, ids.last)
    }

    private static func nonparametricCapability(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (NonparametricCapability.Result, GraphExport?, String?) {
        typealias Output = NonparametricCapability.Output
        typealias Format = GraphExport.RasterFormat
        let input = Array(command.main.tokens.dropFirst())
        var columns = input
        let keys = ["RSUBS", "LSPEC", "USPEC", "TARGET", "TOLER", "CSIXSIGMA", "CAIAGVDA", "PPERFORMANCE",
                    "PCAPABILITY", "MPERFORMANCE", "PERCENT", "PPM", "ONECI", "TWOCI", "NOCI", "CONFIDENCE",
                    "NOCHART", "TITLE", "WTITLE", "GSAVE", "RESOLUTION"]
            + Output.allCases.map(\.rawValue) + Format.allCases.map(\.rawValue)
        var options = NonparametricCapability.Options()
        var writes: [(Output, [Token])] = []
        var used = Set<String>()
        var file: String?, dpi: Double?, format: Format?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для NPCAPA.")
            let args = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if let output = Output(rawValue: key) {
                guard args.count == 1 || (output.isPerformance && (2...3).contains(args.count)) else { throw error }
                writes.append((output, args))
                continue
            }
            if let imageFormat = Format(rawValue: key) {
                guard args.isEmpty, format == nil else { throw error }
                format = imageFormat
                continue
            }
            switch key {
            case "RSUBS":
                guard input.isEmpty, !args.isEmpty else { throw error }
                columns = try expandColumns(args)
            case "LSPEC", "USPEC", "TARGET", "TOLER", "CONFIDENCE", "RESOLUTION":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                switch key {
                case "LSPEC": options.lower = value
                case "USPEC": options.upper = value
                case "TARGET": options.target = value
                case "TOLER": options.tolerance = value
                case "CONFIDENCE": options.confidence = value / 100
                default:
                    guard (36...600).contains(value) else { throw error }
                    dpi = value
                }
            case "NOCHART", "CSIXSIGMA", "CAIAGVDA", "PPERFORMANCE", "PCAPABILITY", "MPERFORMANCE",
                "PERCENT", "PPM", "ONECI", "TWOCI", "NOCI":
                guard args.isEmpty else { throw error }
                if key == "NOCHART" { options.showGraph = false }
                if key == "PERCENT" { options.percent = true }
                if key == "ONECI" { options.interval = .upper }
                if key == "TWOCI" { options.interval = .twoSided }
            case "TITLE", "WTITLE":
                guard args.count == 1, args[0].quoted else { throw error }
                if key == "TITLE" { options.graphTitle = args[0].value }
                else { options.windowTitle = args[0].value }
            case "GSAVE":
                if args.isEmpty { file = "Minitab" }
                else {
                    guard args.count == 1 else { throw error }
                    let token = args[0]
                    if token.quoted { file = token.value }
                    else if let id = try SessionCalculator.constantID(token) { file = sheet.constants?[id]?.text }
                    guard let file, !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw error }
                }
            default: throw error
            }
        }
        let stages = used.intersection(["PPERFORMANCE", "PCAPABILITY", "MPERFORMANCE"])
        guard input.count <= 1, !columns.isEmpty, stages.count <= 1,
              !used.isSuperset(of: ["CSIXSIGMA", "CAIAGVDA"]), !(used.contains("CSIXSIGMA") && !stages.isEmpty),
              !used.isSuperset(of: ["PERCENT", "PPM"]), used.intersection(["ONECI", "TWOCI", "NOCI"]).count <= 1
        else { throw SigmaError.invalid("Проверьте столбцы и взаимоисключающие настройки NPCAPA.") }
        if used.contains("CAIAGVDA") || !stages.isEmpty {
            options.naming = stages.contains("PCAPABILITY") ? .capability : stages.contains("MPERFORMANCE") ? .machine : .performance
        }
        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty { format = Format.allCases.first(where: { $0.matches(suffix) }) }
            guard options.showGraph, suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Для GSAVE включите гистограмму и согласуйте расширение с форматом файла.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Укажите GSAVE для формата или разрешения графика.")
        }
        let source = try columns.map { try column($0, in: sheet) }
        let result = try NonparametricCapability.fit(source, options: options, cancellation: cancellation)
        var output: [Column] = [], ids: [String] = []
        for (kind, destinations) in writes {
            let values = kind.columns(for: result)
            guard destinations.count == 1 || destinations.count == values.count else {
                throw SigmaError.invalid("Число столбцов для \(kind.rawValue) должно соответствовать типу доверительного интервала.")
            }
            ids += try destinations.map { try destination($0, in: &sheet) }
            output += values.prefix(destinations.count)
        }
        if !ids.isEmpty { try sheet.storeAnalysisColumns(output, replacing: ids) }
        let export = file.map { GraphExport(path: $0, plot: .nonparametricCapability(result, format: format ?? .png, dpi: dpi)) }
        return (result, export, ids.last)
    }

    private static func nonnormalCapability(_ command: Command, sheet: inout Worksheet, verb: Verb,
                                            cancellation: () throws -> Void)
        throws -> ([NonnormalCapability.Result], GraphExport?, String?) {
        typealias Output = NonnormalCapability.Output
        typealias Format = GraphExport.RasterFormat
        let sixpack = verb == .nonnormalSixpack, name = verb.rawValue
        let multiple = verb == .multipleNonnormalCapability
        var input = Array(command.main.tokens.dropFirst())
        var grouping: NormalCapability.Grouping?
        var by: [Column] = []
        if sixpack, input.count > 1, let token = input.popLast() {
            if let raw = try scalarArgument(token, sheet: sheet) {
                guard let size = Int(exactly: raw), size > 0 else {
                    throw SigmaError.invalid("Укажите положительный целый размер подгруппы.")
                }
                grouping = .size(size)
            } else {
                grouping = .identifiers(try column(token, in: sheet))
            }
        }
        var groups = try expandColumns(input).map { [$0] }
        let numericKeys = ["LSPEC", "USPEC", "TOLER", "SETS", "SETTHRESHOLD"] + (sixpack ? [] : ["LBOUND", "UBOUND", "TARGET"])
            + (multiple ? ["MINIMUM", "MAXIMUM"] : [])
        let commonKeys = ["RSUBS", "HPARAMETERS", "MTBINDEX", "ISOINDEX", "CSIXSIGMA", "CAIAGVDA",
                          "PPERFORMANCE", "PCAPABILITY", "MPERFORMANCE", "ZBENCH", "CSTAT", "TITLE", "WTITLE", "GSAVE", "RESOLUTION"]
        let chartMethods = [["CCRBAR", "CCSSBAR", "CCSPOOLED"], ["CCSBAR", "CCPOOLED"], ["CCAMR", "CCMMR"], ["BIASED", "UNBIASED"]]
        let analysisKeys = sixpack
            ? chartMethods.flatMap { $0 } + ["BREAKOUT", "RSPAN"]
            : ["NOCHART", "PERCENT", "PPM"] + Output.allCases.map(\.rawValue)
        let keys = numericKeys + commonKeys + analysisKeys + CapabilityDistribution.allCases.map(\.rawValue) + Format.allCases.map(\.rawValue)
            + (multiple ? ["BY", "GHISTOGRAM", "GPPLOT", "DSCALING"] : [])
        var options = NonnormalCapability.Options()
        var diagnostics = NonnormalCapability.SixpackOptions()
        var lists: [String: [Double?]] = [:]
        var historical: [Token]?
        var writes: [(Output, Token)] = []
        var used = Set<String>()
        var file: String?, dpi: Double?, format: Format?, family: CapabilityDistribution?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(name).")
            var args = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if let output = Output(rawValue: key) {
                guard args.count == 1 else { throw error }
                writes.append((output, args[0]))
            } else if let selected = CapabilityDistribution(rawValue: key) {
                guard args.isEmpty, family == nil else { throw error }
                family = selected
            } else if let selected = Format(rawValue: key) {
                guard args.isEmpty, format == nil else { throw error }
                format = selected
            } else if numericKeys.contains(key) {
                lists[key] = try capabilityValues(args, sheet: sheet, missing: true)
            } else {
                switch key {
                case "BY":
                    guard !args.isEmpty else { throw error }
                    by = try expandColumns(args).map { try column($0, in: sheet) }
                case "RSUBS":
                    guard input.isEmpty, !args.isEmpty else { throw error }
                    var amount = 1
                    if let token = args.last, let number = try scalarArgument(token, sheet: sheet) {
                        guard let count = Int(exactly: number), count > 0 else { throw error }
                        amount = count
                        args.removeLast()
                    }
                    let columns = try expandColumns(args)
                    guard !columns.isEmpty, columns.count.isMultiple(of: amount) else { throw error }
                    let width = columns.count / amount
                    groups = stride(from: 0, to: columns.count, by: width).map { Array(columns[$0..<($0 + width)]) }
                    if sixpack { grouping = .acrossRows }
                case "BREAKOUT", "RSPAN":
                    guard args.count == 1, let raw = try scalarArgument(args[0], sheet: sheet),
                          let value = Int(exactly: raw) else { throw error }
                    if key == "BREAKOUT" {
                        guard (1...WorkbookReading.maxCells).contains(value) else { throw error }
                        diagnostics.charts.breakout = value
                    } else {
                        guard (2...100).contains(value) else { throw error }
                        diagnostics.span = value
                    }
                case "HPARAMETERS":
                    guard !args.isEmpty else { throw error }
                    historical = args
                case "TITLE", "WTITLE":
                    guard args.count == 1, args[0].quoted else { throw error }
                    if key == "TITLE" { options.graphTitle = args[0].value }
                    else { options.windowTitle = args[0].value }
                case "GSAVE":
                    if args.isEmpty { file = "Minitab" }
                    else {
                        guard args.count == 1 else { throw error }
                        if args[0].quoted { file = args[0].value }
                        else if let id = try SessionCalculator.constantID(args[0]) { file = sheet.constants?[id]?.text }
                        guard let file, !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw error }
                    }
                case "RESOLUTION":
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), (36...600).contains(value) else { throw error }
                    dpi = value
                default:
                    guard args.isEmpty else { throw error }
                }
            }
        }
        let cases = multiple ? try CapabilityCase.split(expandColumns(input).map { try column($0, in: sheet) },
                                                       by: by, cancellation: cancellation) : nil
        let count = cases?.count ?? groups.count
        let stages = used.intersection(["PPERFORMANCE", "PCAPABILITY", "MPERFORMANCE"])
        guard count > 0, lists.values.allSatisfy({ $0.count == 1 || $0.count == count }),
              stages.count <= 1, !used.isSuperset(of: ["CSIXSIGMA", "CAIAGVDA"]),
              !(used.contains("CSIXSIGMA") && !stages.isEmpty), !used.isSuperset(of: ["MTBINDEX", "ISOINDEX"]),
              !used.isSuperset(of: ["CSTAT", "ZBENCH"]), !used.isSuperset(of: ["PERCENT", "PPM"]),
              chartMethods.allSatisfy({ used.intersection($0).count <= 1 })
        else { throw SigmaError.invalid("Проверьте длину списков параметров и взаимоисключающие настройки \(name).") }
        options.distribution = family ?? .weibull
        if sixpack {
            diagnostics.withinCorrection = !used.contains("BIASED")
            if used.contains("CCMMR") { diagnostics.charts.movingRange = .medianMovingRange }
            if used.contains("CCSSBAR") { diagnostics.charts.smallSubgroups = .deviations }
            if used.contains("CCSPOOLED") { diagnostics.charts.smallSubgroups = .pooled }
            if used.contains("CCPOOLED") { diagnostics.charts.largeSubgroups = .pooled }
            let range = used.contains("CCRBAR"), deviations = !used.isDisjoint(with: ["CCSBAR", "CCSSBAR"])
            if range != deviations { diagnostics.charts.dispersion = range ? .range : .standardDeviation }
            options.sixpack = diagnostics
        }
        options.showGraph = !used.contains("NOCHART")
        options.percent = used.contains("PERCENT")
        options.benchmark = used.contains("ZBENCH")
        options.method = used.contains("ISOINDEX") ? .iso : .zScore
        if used.contains("CAIAGVDA") || !stages.isEmpty {
            options.naming = stages.contains("PCAPABILITY") ? .capability : stages.contains("MPERFORMANCE") ? .machine : .performance
        }
        var parameters: [[Double]] = []
        if let historical {
            let columns = try historical.map { try find($0, in: sheet) }
            if historical.count > 1, columns.allSatisfy({ $0 != nil }) {
                parameters = try historical.map { try capabilityValues([$0], sheet: sheet, missing: false).compactMap { $0 } }
            } else {
                parameters = [try capabilityValues(historical, sheet: sheet, missing: false).compactMap { $0 }]
            }
            guard parameters.count == 1 || parameters.count == count else {
                throw SigmaError.invalid("Для HPARAMETERS укажите один набор параметров или по столбцу на набор данных.")
            }
        }
        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty { format = Format.allCases.first(where: { $0.matches(suffix) }) }
            guard options.showGraph, count <= 300, suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Для GSAVE включите графики, согласуйте формат файла и укажите до 300 наборов данных.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Укажите GSAVE для формата или разрешения графика.")
        }
        var results = try (0..<count).map { index in
            func value(_ key: String) -> Double? {
                guard let list = lists[key] else { return nil }
                return list[list.count == 1 ? 0 : index]
            }
            var settings = options
            settings.lower = value("LSPEC")
            settings.upper = value("USPEC")
            let boundaries = [value("LBOUND") ?? 0, value("UBOUND") ?? 0]
            guard boundaries.allSatisfy({ $0 == 0 || $0 == 1 }) else {
                throw SigmaError.invalid("Укажите 0 или 1 для LBOUND и UBOUND.")
            }
            settings.lowerBoundary = boundaries[0] == 1
            settings.upperBoundary = boundaries[1] == 1
            settings.target = value("TARGET")
            settings.tolerance = value("TOLER") ?? 6
            settings.fixed = value("SETS")
            settings.threshold = value("SETTHRESHOLD")
            if !parameters.isEmpty { settings.historical = parameters[parameters.count == 1 ? 0 : index] }
            let columns: [Column]
            if let cases {
                let process = cases[index]
                columns = [process.column]
                settings.windowTitle = (settings.windowTitle ?? NonnormalCapability.title) + " · " + process.label
            } else {
                columns = try groups[index].map { try column($0, in: sheet) }
            }
            guard Set(columns.map(\.dataRowCount)).count == 1 else {
                throw SigmaError.invalid("Столбцы одного набора RSUBS должны быть одинаковой длины.")
            }
            return try NonnormalCapability.fit(columns, grouping: grouping, options: settings,
                                               probabilityPlot: used.contains("GPPLOT"), cancellation: cancellation)
        }
        if multiple, options.showGraph {
            let scales = try CapabilityHistogramScale.scales(for: results.map {
                CapabilityHistogramScale(bins: $0.bins, references: [$0.options.lower, $0.options.upper, $0.options.target])
            }, independent: used.contains("DSCALING"), minimum: lists["MINIMUM"], maximum: lists["MAXIMUM"])
            for index in results.indices { results[index].histogramScale = scales[index] }
        }
        let ids = try writes.map { try destination($0.1, in: &sheet) }
        if !ids.isEmpty { try sheet.storeAnalysisColumns(writes.map { $0.0.column(for: results) }, replacing: ids) }
        let export = file.map { GraphExport(path: $0, plot: .nonnormalCapability(results, format: format ?? .png, dpi: dpi)) }
        return (results, export, ids.last)
    }

    private static func normalCapability(_ command: Command, sheet: inout Worksheet, verb: Verb,
                                         cancellation: () throws -> Void)
        throws -> ([NormalCapability.Result], GraphExport?, String?) {
        typealias Output = NormalCapability.Output
        typealias Format = GraphExport.RasterFormat
        typealias Estimator = NormalCapability.Estimator
        var input = Array(command.main.tokens.dropFirst())
        let name = verb.rawValue
        let multiple = verb == .multipleNormalCapability
        let betweenWithin = verb == .betweenWithinCapability || verb == .betweenWithinSixpack
            || (multiple && command.subcommands.contains { ["BETWEEN", "BETW"].contains($0.verb) })
        let sixpack = verb == .normalSixpack || verb == .betweenWithinSixpack
        if betweenWithin, !multiple, input.count == 1 { throw SigmaError.invalid("Для \(name) укажите размер или метки подгрупп.") }
        var grouping = NormalCapability.Grouping.size(1)
        var by: [Column] = []
        var sizes: [NormalCapability.Grouping] = []
        var display = true
        if !multiple, input.count > 1, let token = input.popLast() {
            if let raw = try scalarArgument(token, sheet: sheet) {
                guard let size = Int(exactly: raw), size > 0 else { throw SigmaError.invalid("Укажите положительный целый размер подгруппы.") }
                grouping = .size(size)
            } else { grouping = .identifiers(try column(token, in: sheet)) }
        }
        var groups = try expandColumns(input).map { [$0] }
        let sigmaKey = (multiple || betweenWithin) ? "WSIGMA" : "SIGMA"
        let numericKeys = ["LSPEC", "USPEC", "LBOUND", "UBOUND", "TARGET", "MU", "TOLER", "BOXCOX", sigmaKey]
            + (betweenWithin ? ["BSIGMA"] : ["PVALUE"])
            + (multiple ? ["MINIMUM", "MAXIMUM"] : [])
        let flags = ["MTBINDEX", "ISOINDEX", "CSIXSIGMA", "CAIAGVDA", "PPERFORMANCE", "PCAPABILITY",
                     "MPERFORMANCE", "ZBENCH", "CSTAT", "BIASED", "UNBIASED", "OBIASED", "OUNBIASED"]
            + (sixpack ? [] : ["PPM", "PERCENT", "NOCHART", "WITHIN", "OVERALL", "ONECI", "TWOCI", "NOCI", "CONFIDENCE"])
        let methods = Estimator.allCases.filter { $0 != .automatic }.map(\.rawValue)
        let betweenMethods = [Estimator.averageMovingRange, .medianMovingRange, .successive].map(\.rawValue)
        let withinMethods = betweenWithin ? methods.filter { !betweenMethods.contains($0) } : methods
        let smallChart = ["CCRBAR", "CCSSBAR", "CCSPOOLED"], largeChart = ["CCSBAR", "CCPOOLED"]
        let movingChart = ["CCAMR", "CCMMR"]
        let chartFlags = smallChart + largeChart + movingChart
        let outputs = Output.allCases.filter { betweenWithin || !$0.betweenWithinOnly }.map(\.rawValue)
        let commonKeys = ["RSUBS", "RSPAN", "TITLE", "WTITLE", "GSAVE", "RESOLUTION"]
        let transformationKeys = betweenWithin ? [] : ["JOHNSON"]
        let breakoutKeys = verb == .normalSixpack ? ["BREAKOUT"] : []
        let resultKeys = sixpack ? chartFlags + ["TEST"] : outputs
        let exportKeys = Format.allCases.map(\.rawValue)
        let keys = numericKeys + flags + methods + commonKeys + transformationKeys + breakoutKeys + resultKeys + exportKeys
            + (multiple ? ["BY", "SIZE", "BETWEEN", "BRIEF", "GHISTOGRAM", "GNORMAL", "DSCALING"] : [])
        var options = NormalCapability.Options()
        var chart = CapabilitySixpack.Options()
        var lists: [String: [Double?]] = [:], writes: [(Output, Token)] = []
        var used = Set<String>()
        var file: String?, dpi: Double?, format: Format?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(name).")
            var args = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if let output = Output(rawValue: key) {
                guard args.count == 1 else { throw error }
                writes.append((output, args[0]))
            } else if let selected = Format(rawValue: key) {
                guard args.isEmpty, format == nil else { throw error }
                format = selected
            } else if numericKeys.contains(key) {
                if key == "BOXCOX" && args.isEmpty { continue }
                lists[key] = try capabilityValues(args, sheet: sheet, missing: true)
            } else {
                switch key {
                case "BY":
                    guard !args.isEmpty else { throw error }
                    by = try expandColumns(args).map { try column($0, in: sheet) }
                case "SIZE":
                    guard !args.isEmpty else { throw error }
                    sizes = try expandColumns(args).map { token in
                        if let raw = try scalarArgument(token, sheet: sheet) {
                            guard let size = Int(exactly: raw), size > 0 else { throw error }
                            return .size(size)
                        }
                        return .identifiers(try column(token, in: sheet))
                    }
                case "BRIEF":
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), value == 0 || value == 2 else { throw error }
                    display = value == 2
                case "RSUBS":
                    guard input.isEmpty, !args.isEmpty else { throw error }
                    var amount = 1
                    if let token = args.last, let number = try scalarArgument(token, sheet: sheet) {
                        guard let n = Int(exactly: number), n > 0 else { throw error }
                        amount = n
                        args.removeLast()
                    }
                    let columns = try expandColumns(args)
                    guard !columns.isEmpty, columns.count.isMultiple(of: amount) else { throw error }
                    let width = columns.count / amount
                    grouping = .acrossRows
                    groups = stride(from: 0, to: columns.count, by: width).map { Array(columns[$0..<($0 + width)]) }
                case "TITLE", "WTITLE":
                    guard args.count == 1, args[0].quoted else { throw error }
                    if key == "TITLE" { options.graphTitle = args[0].value } else { options.windowTitle = args[0].value }
                case "GSAVE":
                    if args.isEmpty { file = "Minitab" }
                    else {
                        guard args.count == 1 else { throw error }
                        if args[0].quoted { file = args[0].value }
                        else if let id = try SessionCalculator.constantID(args[0]) { file = sheet.constants?[id]?.text }
                        guard let file, !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw error }
                    }
                case "CONFIDENCE", "RESOLUTION", "RSPAN":
                    if betweenWithin && key == "CONFIDENCE" && args.isEmpty { continue }
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                    if key == "CONFIDENCE" { options.confidenceLevel = value / 100 }
                    else if key == "RSPAN" {
                        guard let length = Int(exactly: value) else { throw error }
                        options.span = length
                    } else {
                        guard (36...600).contains(value) else { throw error }
                        dpi = value
                    }
                case "TEST":
                    guard !args.isEmpty else { throw error }
                    chart.tests = try args.map {
                        guard let scalar = try scalarArgument($0, sheet: sheet), let test = Int(exactly: scalar),
                              (1...8).contains(test) else { throw error }
                        return test
                    }.sorted()
                case "BREAKOUT":
                    guard args.count == 1, let raw = try scalarArgument(args[0], sheet: sheet), let count = Int(exactly: raw),
                          (1...WorkbookReading.maxCells).contains(count) else { throw error }
                    chart.breakout = count
                default:
                    guard args.isEmpty else { throw error }
                }
            }
        }
        let cases = multiple ? try CapabilityCase.split(expandColumns(input).map { try column($0, in: sheet) },
                                                       by: by, cancellation: cancellation) : nil
        let count = cases?.count ?? groups.count
        let stages = used.intersection(["PPERFORMANCE", "PCAPABILITY", "MPERFORMANCE"])
        let johnson = used.contains("JOHNSON")
        let exclusive: [[String]] = [
            withinMethods, ["WITHIN", "OVERALL"], ["ZBENCH", "CSTAT"], ["CSIXSIGMA", "CAIAGVDA"],
            ["MTBINDEX", "ISOINDEX"], ["PPM", "PERCENT"], ["ONECI", "TWOCI", "NOCI"],
            ["BIASED", "UNBIASED"], ["OBIASED", "OUNBIASED"]
        ] + (betweenWithin ? [betweenMethods] : []) + (sixpack ? [smallChart, largeChart, movingChart] : [])
            + (verb == .normalSixpack ? [["CCRBAR", "CCSBAR"]] : [])
        guard count > 0, lists.values.allSatisfy({ $0.count == 1 || $0.count == count }),
              sizes.isEmpty || sizes.count == 1 || sizes.count == count,
              exclusive.allSatisfy({ used.intersection($0).count <= 1 }), stages.count <= 1,
              !(used.contains("CSIXSIGMA") && !stages.isEmpty), johnson || !used.contains("PVALUE"),
              !johnson || used.isDisjoint(with: methods + ["WITHIN", "RSPAN", "BIASED", "UNBIASED", "MU", sigmaKey, "BOXCOX"])
        else { throw SigmaError.invalid("Проверьте число наборов, параметры и взаимоисключающие настройки \(name).") }
        options.estimator = withinMethods.first(where: used.contains).flatMap(Estimator.init(rawValue:)) ?? .automatic
        options.scope = used.contains("WITHIN") ? .within : (used.contains("OVERALL") || johnson) ? .overall : .both
        options.confidence = used.contains("ONECI") ? .one : used.contains("TWOCI") ? .two : .none
        options.withinCorrection = !used.contains("BIASED")
        options.overallCorrection = used.contains("OUNBIASED")
        options.boxCox = used.contains("BOXCOX")
        options.showGraph = !used.contains("NOCHART")
        options.percent = used.contains("PERCENT")
        options.benchmark = used.contains("ZBENCH")
        options.method = used.contains("ISOINDEX") ? .iso : .zScore
        if sixpack {
            if used.contains("CCSSBAR") { chart.smallSubgroups = .deviations }
            if used.contains("CCSPOOLED") { chart.smallSubgroups = .pooled }
            if used.contains("CCPOOLED") { chart.largeSubgroups = .pooled }
            if used.contains("CCMMR") { chart.movingRange = .medianMovingRange }
            if verb == .normalSixpack {
                if used.contains("CCRBAR") { chart.dispersion = .range }
                if used.contains("CCSBAR") { chart.dispersion = .standardDeviation }
            }
            options.sixpack = chart
        }
        if used.contains("CAIAGVDA") || !stages.isEmpty {
            options.naming = stages.contains("PCAPABILITY") ? .capability : stages.contains("MPERFORMANCE") ? .machine : .performance
        }
        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty { format = Format.allCases.first(where: { $0.matches(suffix) }) }
            guard options.showGraph, count <= 300, suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Для GSAVE включите графики, согласуйте формат файла и укажите до 300 наборов данных.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Укажите GSAVE для формата или разрешения графика.")
        }
        var results = try (0..<count).map { index in
            func value(_ key: String) -> Double? {
                guard let list = lists[key] else { return nil }
                return list[list.count == 1 ? 0 : index]
            }
            var settings = options
            settings.lower = value("LSPEC")
            settings.upper = value("USPEC")
            settings.target = value("TARGET")
            let bounds = [value("LBOUND") ?? 0, value("UBOUND") ?? 0]
            guard bounds.allSatisfy({ $0 == 0 || $0 == 1 }) else {
                throw SigmaError.invalid("Укажите 0 или 1 для LBOUND и UBOUND.")
            }
            settings.lowerBoundary = bounds[0] == 1
            settings.upperBoundary = bounds[1] == 1
            settings.tolerance = value("TOLER") ?? 6
            settings.historicalMean = value("MU")
            settings.historicalSigma = value(sigmaKey)
            if betweenWithin {
                var variation = BetweenWithinCapability.Options(historicalBetween: value("BSIGMA"))
                if let method = betweenMethods.first(where: used.contains).flatMap(Estimator.init(rawValue:)) {
                    variation.estimator = method
                }
                settings.betweenWithin = variation
            }
            settings.lambda = value("BOXCOX")
            settings.johnsonCriterion = johnson ? value("PVALUE") ?? JohnsonTransformation.defaultCriterion : nil
            if let cases {
                let process = cases[index]
                let subgroup = sizes.isEmpty ? grouping : sizes[sizes.count == 1 ? 0 : index]
                let label = betweenWithin ? BetweenWithinCapability.title : NormalCapability.title
                settings.windowTitle = (settings.windowTitle ?? label) + " · " + process.label
                return try NormalCapability.fit([process.column], grouping: process.grouping(subgroup),
                                                options: settings, probabilityPlot: used.contains("GNORMAL"),
                                                cancellation: cancellation)
            }
            let columns = try groups[index].map { try column($0, in: sheet) }
            return try NormalCapability.fit(columns, grouping: grouping, options: settings, cancellation: cancellation)
        }
        if multiple, options.showGraph {
            let scales = try CapabilityHistogramScale.scales(for: results.map {
                CapabilityHistogramScale(bins: $0.bins, references: [$0.plotLower, $0.plotUpper, $0.plotTarget])
            }, independent: used.contains("DSCALING"), minimum: lists["MINIMUM"], maximum: lists["MAXIMUM"])
            for index in results.indices { results[index].histogramScale = scales[index] }
        }
        let ids = try writes.map { try destination($0.1, in: &sheet) }
        if !ids.isEmpty { try sheet.storeAnalysisColumns(writes.map { $0.0.column(for: results) }, replacing: ids) }
        let export = file.map { GraphExport(path: $0, plot: .normalCapability(results, format: format ?? .png, dpi: dpi)) }
        return (display ? results : [], export, ids.last)
    }

    private static func agreementStudy(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> AttributeAgreement.Result {
        guard command.main.tokens.count == 1 else { throw SigmaError.invalid("Для ATGAGE задайте столбцы подкомандами.") }
        let keys = ["SAMPLES", "APPRAISERS", "RESPONSE", "UNSTACK", "NAMES", "ATTRIBUTE", "ORDINAL", "COHEN",
                    "CONFIDENCE", "GAPPRAISER", "GATTRIBUTE", "ONEDOC", "DISAGREEMENT", "BRIEF", "DATE", "USER", "PRODUCT", "MISC"]
        var options = AttributeAgreement.Options()
        options.withinGraph = false
        options.standardGraph = false
        options.together = false
        var columns: [String: Column] = [:]
        var responses: [Column] = []
        var layout: [Int] = []
        var names: [Token] = []
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ATGAGE.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            switch key {
            case "SAMPLES", "APPRAISERS", "ATTRIBUTE":
                guard args.count == 1 else { throw error }
                columns[key] = try column(args[0], in: sheet)
            case "RESPONSE":
                guard !args.isEmpty else { throw error }
                responses = try expandColumns(args).map { try column($0, in: sheet) }
            case "NAMES":
                guard !args.isEmpty else { throw error }
                names = args
            case "UNSTACK":
                guard args.count == 2 else { throw error }
                layout = try args.map {
                    guard let value = try scalarArgument($0, sheet: sheet), let number = Int(exactly: value), number > 0 else { throw error }
                    return number
                }
            case "CONFIDENCE", "BRIEF":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                if key == "CONFIDENCE" { options.confidence = value > 1 ? value / 100 : value }
                else {
                    guard let level = Int(exactly: value), (0...2).contains(level) else { throw error }
                    options.brief = level
                }
            case "DATE", "USER", "PRODUCT", "MISC":
                guard args.count == 1 else { throw error }
                let token = args[0]
                if token.quoted { options.notes[key] = token.value }
                else if let id = try SessionCalculator.constantID(token), let text = sheet.constants?[id]?.text {
                    options.notes[key] = text
                } else { throw error }
            default:
                guard args.isEmpty else { throw error }
                switch key {
                case "ORDINAL": options.ordinal = true
                case "COHEN": options.cohen = true
                case "DISAGREEMENT": options.disagreement = true
                case "GAPPRAISER": options.withinGraph = true
                case "GATTRIBUTE": options.standardGraph = true
                case "ONEDOC": options.together = true
                default: throw error
                }
            }
        }
        let input: AttributeAgreement.Input
        if layout.isEmpty {
            guard let samples = columns["SAMPLES"], let appraisers = columns["APPRAISERS"], responses.count == 1 else {
                throw SigmaError.invalid("Для длинного формата ATGAGE нужны SAMPLES, APPRAISERS и один RESPONSE.")
            }
            input = .stacked(samples: samples, appraisers: appraisers, response: responses[0])
        } else {
            guard columns["SAMPLES"] == nil, columns["APPRAISERS"] == nil else {
                throw SigmaError.invalid("UNSTACK задают без SAMPLES и APPRAISERS.")
            }
            let labels: [Cell]?
            if names.isEmpty { labels = nil }
            else if names.count == 1, let labelColumn = try find(names[0], in: sheet) {
                labels = Array(labelColumn.values.prefix(labelColumn.dataRowCount))
            } else {
                labels = try names.map { token in
                    if token.quoted { return .text(token.value) }
                    if let id = try SessionCalculator.constantID(token), let cell = sheet.resolvedConstant(id)?.cell { return cell }
                    if let number = token.number, number.isFinite { return .number(number) }
                    throw SigmaError.invalid("Для NAMES укажите столбец имён, константы или текст в кавычках.")
                }
            }
            input = .wide(responses: responses, appraisers: layout[0], trials: layout[1], names: labels)
        }
        return try AttributeAgreement.fit(input, standard: columns["ATTRIBUTE"], options: options, cancellation: cancellation)
    }

    private static func attributeGageStudy(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (AttributeGage.Result, String?) {
        guard command.main.tokens.count == 1 else { throw SigmaError.invalid("Для LONGMETHOD задайте столбцы подкомандами.") }
        let keys = ["PARTS", "REFERENCE", "RESPONSE", "ATTRIBUTE", "USELOW", "USEHIGH", "TOLERANCE", "REGTEST",
                    "GAGE", "DATE", "USER", "GTOL", "MISC", "TITLE", "STORE"]
        var options = AttributeGage.Options()
        var columns: [String: Column] = [:]
        var trials = AttributeGage.Trials.binary
        var limits: [Double] = []
        var used = Set<String>()
        var destinationToken: Token?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для LONGMETHOD.")
            let verb = clause.verb == "GTOLERANCE" ? "GTOL" : clause.verb
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == verb }) ?? keys.first(where: { $0.prefix(4) == verb }),
                  used.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            switch key {
            case "PARTS", "REFERENCE", "RESPONSE":
                guard args.count == 1 || (key == "RESPONSE" && args.count == 2) else { throw error }
                columns[key] = try column(args[0], in: sheet)
                if args.count == 2 {
                    if let value = try scalarArgument(args[1], sheet: sheet) {
                        guard let count = Int(exactly: value) else { throw error }
                        trials = .count(count)
                    } else {
                        trials = .column(try column(args[1], in: sheet))
                    }
                }
            case "USELOW", "USEHIGH", "REGTEST":
                guard args.isEmpty else { throw error }
                if key == "USEHIGH" { options.useUpper = true }
                if key == "REGTEST" { options.regressionTest = true }
            case "TOLERANCE":
                guard (1...2).contains(args.count) else { throw error }
                limits = try args.map {
                    guard let number = try scalarArgument($0, sheet: sheet) else { throw error }
                    return number
                }
            case "ATTRIBUTE":
                guard let token = args.first, args.count == 1 else { throw error }
                if let id = try SessionCalculator.constantID(token), let value = sheet.resolvedConstant(id)?.cell {
                    options.attribute = value
                } else if let number = token.number {
                    options.attribute = .number(number)
                } else if token.quoted { options.attribute = .text(token.value) }
                else { throw error }
            case "STORE":
                guard args.count == 1 else { throw error }
                destinationToken = args[0]
            default:
                guard let token = args.first, args.count == 1 else { throw error }
                let value: String
                if token.quoted { value = token.value }
                else if key == "DATE", let id = try SessionCalculator.constantID(token), let date = sheet.constants?[id]?.text {
                    value = date
                } else { throw error }
                if key == "TITLE" { options.title = value }
                else { options.notes[key] = value }
            }
        }
        guard let parts = columns["PARTS"], let reference = columns["REFERENCE"], let response = columns["RESPONSE"],
              used.contains("USELOW") != used.contains("USEHIGH"), let first = limits.first else {
            throw SigmaError.invalid("Для LONGMETHOD нужны PARTS, REFERENCE, RESPONSE, USELOW или USEHIGH и TOLERANCE.")
        }
        if !options.useUpper || limits.count == 2 { options.lower = first }
        if options.useUpper || limits.count == 2 { options.upper = limits.last }
        let result = try AttributeGage.fit(parts: parts, reference: reference, response: response, trials: trials,
                                           options: options, cancellation: cancellation)
        let stored = try destinationToken.map { try destination($0, in: &sheet) }
        if let stored { try sheet.storeNumericColumns([result.storageColumn], replacing: [stored]) }
        return (result, stored)
    }

    private static func gageChart(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> GageRunChart.Result {
        guard command.main.tokens.count == 1 else { throw SigmaError.invalid("Для RNGAGE задайте столбцы подкомандами.") }
        let keys = ["PARTS", "OPERS", "RESPONSE", "TRIAL", "MU", "GAGE", "DATE", "USER", "GTOL", "MISC", "TITLE"]
        var options = GageRunChart.Options()
        var columns: [String: Column] = [:]
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для RNGAGE.")
            let verb = clause.verb == "TRIALS" ? "TRIAL" : clause.verb
            guard !clause.tokens[0].quoted, clause.tokens.count == 2,
                  let key = keys.first(where: { $0 == verb }) ?? keys.first(where: { $0.prefix(4) == verb }),
                  used.insert(key).inserted else { throw error }
            let value = clause.tokens[1]
            switch key {
            case "PARTS", "OPERS", "RESPONSE", "TRIAL":
                columns[key] = try column(value, in: sheet)
            case "MU":
                guard let number = try scalarArgument(value, sheet: sheet) else { throw error }
                options.historicalMean = number
            default:
                let text: String
                if value.quoted { text = value.value }
                else if key == "DATE", let id = try SessionCalculator.constantID(value), let date = sheet.constants?[id]?.text {
                    text = date
                } else { throw error }
                if key == "TITLE" { options.graphTitle = text }
                else { options.notes[key] = text }
            }
        }
        guard let parts = columns["PARTS"], let operators = columns["OPERS"], let measurements = columns["RESPONSE"] else {
            throw SigmaError.invalid("Для RNGAGE нужны PARTS, OPERS и RESPONSE.")
        }
        return try GageRunChart.fit(parts: parts, operators: operators, measurements: measurements, trials: columns["TRIAL"],
                                    options: options, cancellation: cancellation)
    }

    private static func linearityStudy(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> AnalysisRun {
        guard command.main.tokens.count == 1 else { throw SigmaError.invalid("Для LNGAGE задайте столбцы подкомандами.") }
        let keys = ["PARTS", "REFERENCE", "RESPONSE", "SIGMA", "STDEV", "GAGE", "DATE", "USER", "GTOL", "MISC", "TITLE"]
        var options = GageLinearity.Options()
        var columns: [String: Column] = [:]
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для LNGAGE.")
            let args = clause.tokens.dropFirst()
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if key == "STDEV" {
                guard args.isEmpty else { throw error }
                options.method = .standardDeviation
                continue
            }
            guard args.count == 1, let value = args.first else { throw error }
            switch key {
            case "PARTS", "REFERENCE", "RESPONSE":
                columns[key] = try column(value, in: sheet)
            case "SIGMA":
                guard let number = try scalarArgument(value, sheet: sheet) else { throw error }
                options.processVariation = number
            default:
                let text: String
                if value.quoted { text = value.value }
                else if key == "DATE", let id = try SessionCalculator.constantID(value), let date = sheet.constants?[id]?.text {
                    text = date
                } else { throw error }
                if key == "TITLE" { options.graphTitle = text }
                else { options.notes[key] = text }
            }
        }
        guard let parts = columns["PARTS"], let reference = columns["REFERENCE"], let response = columns["RESPONSE"] else {
            throw SigmaError.invalid("Для LNGAGE нужны PARTS, REFERENCE и RESPONSE.")
        }
        let result = try GageLinearity.fit(parts: parts, reference: reference, response: response,
                                          options: options, cancellation: cancellation)
        var report = result.report(in: sheet, sourceColumns: [parts.id, reference.id, response.id])
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return report
    }

    private static func typeOneStudy(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> TypeOneGage.Result {
        guard command.main.tokens.count == 2 else { throw SigmaError.invalid("Для TOGAGE укажите столбец измерений.") }
        let measurements = try column(command.main.tokens[1], in: sheet)
        let limits = ["TOLERANCE", "LSL", "USL"]
        let texts = ["GAGE", "DATE", "USER", "MISC", "TITLE"]
        let keys = limits + texts + ["REFERENCE", "CGCONSTANT", "STUDYVAR", "RESOLUTION", "NOBIASTEST",
                                     "VDA5", "CALIBRATION", "LINEARITY", "REST"]
        var values: [String: Double] = [:]
        var notes: [String: String] = [:]
        var tolerance: TypeOneGage.Tolerance?
        var uncertainty = TypeOneGage.Uncertainty()
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для TOGAGE.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            switch key {
            case "VDA5", "NOBIASTEST":
                guard args.isEmpty else { throw error }
            case "REST":
                guard used.contains("VDA5") else { throw error }
                uncertainty.otherFactors = try gageFactors(args, sheet: sheet, error: error)
            case "GAGE", "DATE", "USER", "MISC", "TITLE":
                guard args.count == 1 else { throw error }
                if args[0].quoted { notes[key] = args[0].value }
                else if key == "DATE", let id = try SessionCalculator.constantID(args[0]), let text = sheet.constants?[id]?.text {
                    notes[key] = text
                } else { throw error }
            default:
                guard (1...(key == "TOLERANCE" ? 2 : 1)).contains(args.count),
                      let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                if limits.contains(key) {
                    guard tolerance == nil else { throw error }
                    // The trailing constant in the legacy TOLERANCE syntax does not change the width.
                    if args.count == 2, try scalarArgument(args[1], sheet: sheet) == nil { throw error }
                    switch key {
                    case "LSL": tolerance = .lower(value)
                    case "USL": tolerance = .upper(value)
                    default: tolerance = .width(value)
                    }
                } else if key == "CALIBRATION" || key == "LINEARITY" {
                    guard used.contains("VDA5") else { throw error }
                    if key == "CALIBRATION" { uncertainty.calibration = value }
                    else { uncertainty.linearity = value }
                } else {
                    values[key] = value
                }
            }
        }
        guard let reference = values["REFERENCE"], let tolerance else {
            throw SigmaError.invalid("Для TOGAGE задайте REFERENCE и одну из подкоманд TOLERANCE, LSL или USL.")
        }
        var options = TypeOneGage.Options(reference: reference, tolerance: tolerance)
        options.multiplier = values["STUDYVAR"] ?? 6
        options.tolerancePercent = values["CGCONSTANT"] ?? 20
        options.resolution = values["RESOLUTION"]
        options.testBias = !used.contains("NOBIASTEST")
        options.graphTitle = notes.removeValue(forKey: "TITLE")
        options.notes = notes
        if used.contains("VDA5") { options.vda5 = uncertainty }
        return try TypeOneGage.fit(measurements, options: options, cancellation: cancellation)
    }

    private static func gageFactors(_ args: [Token], sheet: Worksheet, error: AtLine) throws -> [Double] {
        guard (1...100).contains(args.count) else { throw error }
        if args.count == 1, let input = try find(args[0], in: sheet) { return try GageVDA5.factors(in: input) }
        return try args.map {
            guard let value = try scalarArgument($0, sheet: sheet) else { throw error }
            return value
        }
    }

    private static func acceptanceSampling(_ command: Command, sheet: inout Worksheet,
                                           cancellation: () throws -> Void) throws -> (AcceptanceSampling.Result, String?) {
        let main = Array(command.main.tokens.dropFirst())
        guard main.count == 1, let model = try scalarArgument(main[0], sheet: sheet), model == 1 || model == 2 else {
            throw SigmaError.invalid("Укажите AASA 1 для несоответствующих изделий или AASA 2 для числа дефектов.")
        }
        var options = AcceptanceSampling.Options()
        options.model = model == 1 ? .binomial : .poisson
        var action: String?
        var unit: AcceptanceSampling.Unit?
        var sizes: [Int] = [], counts: [Int] = []
        var curves: Set<AcceptanceSampling.Curve> = []
        var seen: Set<String> = []
        var writes: [(String, Token)] = []
        let store = ["SSIZE", "SANUMBER", "SDEFECTIVES", "SPACCEPT", "SPREJECT", "SAOQ", "SATI"]
        let keys = ["CREATE", "COMPARE", "ALPHA", "BETA", "UBALPHA", "UBBETA", "SIZE", "ANUMBER", "AQL", "RQL",
                    "LOTSIZE", "HYPERGEOMETRIC", "ONEGRAPH", "DEFECTIVES"]
            + AcceptanceSampling.Unit.allCases.map(\.rawValue) + AcceptanceSampling.Curve.allCases.map(\.rawValue) + store
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для AASA.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                return value
            }
            func numbers() throws -> [Double] {
                guard args.allSatisfy({ !$0.quoted }) else { throw error }
                return try ToleranceSampleSize.expandList(args.map(\.value)) { try number(Token(value: $0)) }
            }
            switch key {
            case "CREATE", "COMPARE":
                guard args.isEmpty, action == nil else { throw error }
                action = key
            case "ALPHA", "BETA", "UBALPHA", "UBBETA", "AQL", "RQL", "LOTSIZE":
                guard args.count == 1 else { throw error }
                let value = try number(args[0])
                switch key {
                case "ALPHA": options.alpha = value
                case "BETA": options.beta = value
                case "UBALPHA": options.upperAlpha = value
                case "UBBETA": options.upperBeta = value
                case "AQL": options.aql = value
                case "RQL": options.rql = value
                default:
                    guard let lot = Int(exactly: value) else { throw error }
                    options.lotSize = lot
                }
            case "SIZE", "ANUMBER":
                let values = try numbers()
                let integers = values.compactMap(Int.init(exactly:))
                guard integers.count == values.count else { throw error }
                if key == "SIZE" { sizes = integers } else { counts = integers }
            case "DEFECTIVES":
                options.additionalLevels = try numbers()
            case "HYPERGEOMETRIC":
                guard args.isEmpty, model == 1 else { throw error }
                options.model = .hypergeometric
            case "ONEGRAPH":
                guard args.isEmpty else { throw error }
                options.oneGraph = true
            default:
                if let selected = AcceptanceSampling.Unit(rawValue: key) {
                    guard args.isEmpty, unit == nil else { throw error }
                    unit = selected
                } else if let curve = AcceptanceSampling.Curve(rawValue: key) {
                    guard args.isEmpty else { throw error }
                    curves.insert(curve)
                } else {
                    guard args.count == 1 else { throw error }
                    writes.append((key, args[0]))
                }
            }
        }
        if let unit { options.unit = unit }
        if !curves.isEmpty { options.curves = curves }
        let request: AcceptanceSampling.Request
        switch action {
        case "CREATE":
            guard sizes.isEmpty, counts.isEmpty else {
                throw SigmaError.invalid("Подкоманды SIZE и ANUMBER задаются при сравнении планов.")
            }
            request = .create
        case "COMPARE":
            guard seen.isDisjoint(with: ["ALPHA", "BETA", "UBALPHA", "UBBETA"]) else {
                throw SigmaError.invalid("Пределы рисков задаются при создании плана.")
            }
            request = .compare(sampleSizes: sizes, acceptanceNumbers: counts)
        default:
            throw SigmaError.invalid("Выберите CREATE или COMPARE.")
        }
        let result = try AcceptanceSampling.run(request, options: options, cancellation: cancellation)
        let points = result.evaluations.flatMap(\.points)
        let id = try storeSamplingOutputs(writes, sheet: &sheet) { key in
            switch key {
            case "SSIZE": result.evaluations.map { Double($0.plan.sampleSize) }
            case "SANUMBER": result.evaluations.map { Double($0.plan.acceptanceNumber) }
            case "SDEFECTIVES": points.map(\.quality)
            case "SPACCEPT": points.map(\.accepting)
            case "SPREJECT": points.map(\.rejecting)
            case "SAOQ": points.map(\.outgoingQuality)
            default: points.map(\.totalInspection)
            }
        }
        return (result, id)
    }

    private static func variableAcceptanceSampling(_ command: Command, sheet: inout Worksheet,
                                                   cancellation: () throws -> Void) throws -> (VariableAcceptanceSampling.Result, String?) {
        guard command.main.tokens.count == 1 else {
            throw SigmaError.invalid("Параметры VASAMPLING задаются в подкомандах.")
        }
        var options = VariableAcceptanceSampling.Options()
        var action: String?, unit: AcceptanceSampling.Unit?
        var sizes: [Int] = [], distances: [Double] = []
        var curves: Set<AcceptanceSampling.Curve> = []
        var seen: Set<String> = []
        var writes: [(String, Token)] = []
        let stored = ["SSIZE", "SANUMBER", "SDEFECTIVES", "SPACCEPT", "SPREJECT", "SAOQ", "SATI"]
        let keys = ["CREATE", "COMPARE", "ALPHA", "BETA", "SIZE", "CDISTANCE", "LSPEC", "USPEC", "SIGMA",
                    "AQL", "RQL", "LOTSIZE", "WALLIS", "ONEGRAPH", "GAREGION", "DEFECTIVES"]
            + AcceptanceSampling.Unit.allCases.map(\.rawValue) + AcceptanceSampling.Curve.allCases.map(\.rawValue) + stored
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для VASAMPLING.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                return value
            }
            switch key {
            case "CREATE", "COMPARE":
                guard args.isEmpty, action == nil else { throw error }
                action = key
            case "SIZE", "CDISTANCE", "DEFECTIVES":
                guard args.allSatisfy({ !$0.quoted }) else { throw error }
                let values = try ToleranceSampleSize.expandList(args.map(\.value)) { try number(Token(value: $0)) }
                if key == "CDISTANCE" { distances = values }
                else if key == "DEFECTIVES" { options.additionalLevels = values }
                else {
                    sizes = values.compactMap(Int.init(exactly:))
                    guard sizes.count == values.count else { throw error }
                }
            case "AQL", "RQL", "ALPHA", "BETA", "LSPEC", "USPEC", "SIGMA", "LOTSIZE":
                guard args.count == 1 else { throw error }
                let value = try number(args[0])
                switch key {
                case "AQL": options.aql = value
                case "RQL": options.rql = value
                case "ALPHA": options.alpha = value
                case "BETA": options.beta = value
                case "LSPEC": options.specifications.lower = value
                case "USPEC": options.specifications.upper = value
                case "SIGMA": options.specifications.sigma = value
                default:
                    guard let lot = Int(exactly: value) else { throw error }
                    options.lotSize = lot
                }
            case "WALLIS", "ONEGRAPH", "GAREGION":
                guard args.isEmpty else { throw error }
                if key == "WALLIS" { options.specifications.wallis = true }
                else if key == "ONEGRAPH" { options.oneGraph = true }
                else { options.acceptanceRegion = true }
            default:
                if let selected = AcceptanceSampling.Unit(rawValue: key) {
                    guard args.isEmpty, unit == nil else { throw error }
                    unit = selected
                } else if let curve = AcceptanceSampling.Curve(rawValue: key) {
                    guard args.isEmpty else { throw error }
                    curves.insert(curve)
                } else {
                    guard args.count == 1 else { throw error }
                    writes.append((key, args[0]))
                }
            }
        }
        if let unit { options.unit = unit }
        if !curves.isEmpty || options.acceptanceRegion { options.curves = curves }
        let request: VariableAcceptanceSampling.Request
        switch action {
        case "CREATE":
            guard sizes.isEmpty, distances.isEmpty else {
                throw SigmaError.invalid("Подкоманды SIZE и CDISTANCE задаются при сравнении планов.")
            }
            request = .create
        case "COMPARE":
            guard seen.isDisjoint(with: ["ALPHA", "BETA"]) else {
                throw SigmaError.invalid("Подкоманды ALPHA и BETA задаются при создании плана.")
            }
            request = .compare(sampleSizes: sizes, criticalDistances: distances)
        default:
            throw SigmaError.invalid("Выберите CREATE или COMPARE.")
        }
        let result = try VariableAcceptanceSampling.run(request, options: options, cancellation: cancellation)
        let points = result.evaluations.flatMap(\.points)
        let id = try storeSamplingOutputs(writes, sheet: &sheet) { key in
            switch key {
            case "SSIZE": result.evaluations.map { Double($0.plan.sampleSize) }
            case "SANUMBER": result.evaluations.map(\.plan.criticalDistance)
            case "SDEFECTIVES": points.map(\.quality)
            case "SPACCEPT": points.map(\.accepting)
            case "SPREJECT": points.map(\.rejecting)
            case "SAOQ": points.map(\.outgoingQuality)
            default: points.map(\.totalInspection)
            }
        }
        return (result, id)
    }

    private static func acceptanceDecision(_ command: Command, sheet: Worksheet) throws -> VariableAcceptanceSampling.Decision {
        let main = Array(command.main.tokens.dropFirst())
        guard main.count == 1 else { throw SigmaError.invalid("Укажите столбец измерений после ARDECISION.") }
        let input = try column(main[0], in: sheet)
        var specifications = VariableAcceptanceSampling.Specifications()
        var distance: Double?, seen: Set<String> = []
        let keys = ["LSPEC", "USPEC", "SIGMA", "CDISTANCE", "WALLIS"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ARDECISION.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            if key == "WALLIS" {
                guard args.isEmpty else { throw error }
                specifications.wallis = true
                continue
            }
            guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
            switch key {
            case "LSPEC": specifications.lower = value
            case "USPEC": specifications.upper = value
            case "SIGMA": specifications.sigma = value
            default: distance = value
            }
        }
        guard let distance else { throw SigmaError.invalid("Укажите критическое расстояние CDISTANCE.") }
        return try VariableAcceptanceSampling.decide(input, specifications: specifications, criticalDistance: distance)
    }

    private static func storeSamplingOutputs(_ writes: [(String, Token)], sheet: inout Worksheet,
                                             values: (String) -> [Double?]) throws -> String? {
        guard !writes.isEmpty else { return nil }
        let ids = try writes.map { try destination($0.1, in: &sheet) }
        let outputs = writes.map { values($0.0) }
        let rows = outputs.map(\.count).max() ?? 0
        let columns = zip(writes, outputs).map { write, output in
            let cells = output.map { $0.map(Cell.number) ?? .missing }
            return Column(id: "", name: write.0, kind: .numeric,
                          values: cells + Array(repeating: .missing, count: rows - cells.count),
                          storedRowCount: cells.count)
        }
        try sheet.storeAnalysisColumns(columns, replacing: ids)
        return ids.last
    }

    private static func estimationTestPlan(_ command: Command, sheet: Worksheet,
                                           cancellation: () throws -> Void) throws -> EstimationTestPlan.Result {
        guard command.main.tokens.count == 1 else {
            throw SigmaError.invalid("Параметры ETESTPLAN задаются в подкомандах.")
        }
        var options = EstimationTestPlan.Options()
        var distribution: EstimationTestPlan.Distribution?, target: EstimationTestPlan.Target?
        var precision: [Double]?, percentiles: [Double] = [], times: [Double] = []
        var right: (key: String, args: [Token], error: AtLine)?
        var weights: [Token] = []
        var inspection: (scheme: String, values: [Double])?
        var count: Int?
        var seen: Set<String> = []
        let words = ["EPTILE", "ERELIABILITY", "DLOWER", "DUPPER", "SCLOCATION", "SHSCALE", "SETSHSCALE", "PTILE",
                     "TIME", "UPTIME", "UPFAIL", "PRPGROUP", "NINSPECTIONS", "ESITIMES", "EPITIMES", "ESILTIMES",
                     "CONFIDENCE", "TWOSIDED"] + EstimationTestPlan.Distribution.allCases.map(\.rawValue)
        func number(_ token: Token, _ error: AtLine) throws -> Double {
            guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
            return value
        }
        func list(_ tokens: [Token], _ error: AtLine) throws -> [Double] {
            guard tokens.allSatisfy({ !$0.quoted }) else { throw error }
            return try ToleranceSampleSize.expandList(tokens.map(\.value)) {
                try number(Token(value: $0), error)
            }
        }
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ETESTPLAN.")
            let alias = clause.verb == "PRPBROUP" ? "PRPGROUP" : clause.verb
            guard !clause.tokens[0].quoted,
                  let key = words.first(where: { $0 == alias || $0.prefix(4) == alias }),
                  seen.insert(key).inserted else { throw error }
            switch key {
            case "EPTILE", "ERELIABILITY":
                guard args.count == 1, target == nil else { throw error }
                let value = try number(args[0], error)
                target = key == "EPTILE" ? .percentile(value / 100) : .reliability(time: value)
            case "DLOWER", "DUPPER":
                guard precision == nil else { throw error }
                options.bound = key == "DLOWER" ? .lower : .upper
                precision = try list(args, error)
            case "SCLOCATION", "SHSCALE", "SETSHSCALE", "CONFIDENCE", "NINSPECTIONS":
                guard args.count == 1 else { throw error }
                let value = try number(args[0], error)
                switch key {
                case "SCLOCATION": options.planning.location = value
                case "CONFIDENCE": options.confidence = value < 1 ? value : value / 100
                case "NINSPECTIONS":
                    guard let integer = Int(exactly: value) else { throw error }
                    count = integer
                default:
                    guard options.planning.shapeOrScale == nil else { throw error }
                    options.planning.shapeOrScale = value
                    options.planning.knownShapeOrScale = key == "SETSHSCALE"
                }
            case "PTILE", "TIME":
                let values = try list(args, error)
                guard (1...2).contains(values.count) else { throw error }
                if key == "PTILE" { percentiles = values } else { times = values }
            case "UPTIME", "UPFAIL":
                guard right == nil, !args.isEmpty else { throw error }
                right = (key, args, error)
            case "PRPGROUP":
                guard !args.isEmpty else { throw error }
                weights = args
            case "ESITIMES", "EPITIMES", "ESILTIMES":
                let numberOfArgs = key == "ESILTIMES" ? 2 : 1
                guard inspection == nil, args.count == numberOfArgs else { throw error }
                inspection = (key, try args.map { try number($0, error) })
            case "TWOSIDED":
                guard args.isEmpty else { throw error }
                options.twoSided = true
            default:
                guard args.isEmpty, distribution == nil,
                      let selected = EstimationTestPlan.Distribution(rawValue: key) else { throw error }
                distribution = selected
            }
        }
        if let distribution { options.distribution = distribution }
        guard percentiles.count == times.count else { throw SigmaError.invalid("Сопоставьте значения PTILE и TIME.") }
        options.planning.percentiles = zip(percentiles, times).map { .init(probability: $0 / 100, time: $1) }
        guard let target, let precision else {
            throw SigmaError.invalid("Укажите оцениваемый параметр и точность для одной из границ.")
        }

        var censoring: [EstimationTestPlan.Censoring] = [.none]
        var inputs: [String] = []
        if let right {
            guard inspection == nil, count == nil else {
                throw SigmaError.invalid("Выберите одну схему цензурирования.")
            }
            let byTime = right.key == "UPTIME"
            let reference = try expandColumns(right.args)
            let columns = try reference.map { try find($0, in: sheet) }
            if columns.contains(where: { $0 != nil }) {
                let values = columns.compactMap { $0 }
                guard values.count == columns.count else { throw right.error }
                let allocations = try expandColumns(weights).map { try column($0, in: sheet) }
                censoring = try EstimationTestPlan.rightCensoring(values: values, percentages: allocations, byTime: byTime)
                inputs = (values + allocations).map(\.name)
            } else {
                guard weights.isEmpty else { throw right.error }
                censoring = try list(right.args, right.error).map { value in
                    if byTime { return .rightTime([.init(value: value, fraction: 1)]) }
                    return .rightFailures([.init(value: value / 100, fraction: 1)])
                }
            }
        } else {
            guard weights.isEmpty, (inspection != nil) == (count != nil) else {
                throw SigmaError.invalid("Сопоставьте схему инспекций и число проверок. Доли групп задаются со столбцами цензурирования.")
            }
            if let inspection, let count {
                let values = inspection.values
                switch inspection.scheme {
                case "ESITIMES": censoring = [.equalTime(count: count, last: values[0])]
                case "EPITIMES": censoring = [.equalFailures(count: count, total: values[0] / 100)]
                default: censoring = [.equalLogTime(count: count, first: values[0], last: values[1])]
                }
            }
        }
        return try EstimationTestPlan.run(target: target, precisions: precision, censoring: censoring,
                                         options: options, inputColumns: inputs, cancellation: cancellation)
    }

    private static func acceleratedTestPlan(_ command: Command, sheet: Worksheet,
                                            cancellation: () throws -> Void) throws -> AcceleratedTestPlan.Result {
        typealias Plan = AcceleratedTestPlan
        guard command.main.tokens.count == 1 else {
            throw SigmaError.invalid("Параметры ALTTESTPLAN задаются в подкомандах.")
        }
        var options = Plan.Options(), distribution: Plan.Distribution?, relationship: Plan.Relationship?
        var target: Plan.Target?, calculation: Plan.Calculation?
        var designStress: Double?, step: Double?, bestCount: Int?
        var percentiles: [Double] = [], times: [Double] = [], pointStresses: [Double] = []
        var stresses: [[Double]] = [], allocations: [[Double]] = [], inputColumns: [String] = []
        var censoring: (key: String, values: [Double], error: AtLine)?
        var inspectionCounts: [Int]?
        var seen: Set<String> = []
        let words = ["EPTILE", "ERELIABILITY", "SAMPLE", "DLOWER", "DUPPER", "SHSCALE", "SETSHSCALE",
                     "PTILE", "TIME", "STRESSES", "INTERCEPT", "SLOPE", "DSTRESS", "TSTRESSES", "ALLOCATIONS",
                     "INCRANGES", "NBESTPLANS", "UPTIME", "UPFAIL", "NINSPECTIONS", "ESITIMES", "EPITIMES",
                     "ESILTIMES", "CONFIDENCE", "TWOSIDED"]
            + Plan.Distribution.allCases.map(\.rawValue) + Plan.Relationship.allCases.map(\.rawValue)
        func number(_ token: Token, _ error: AtLine) throws -> Double {
            guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
            return value
        }
        func list(_ tokens: [Token], _ error: AtLine) throws -> [Double] {
            guard !tokens.isEmpty, tokens.allSatisfy({ !$0.quoted }) else { throw error }
            return try ToleranceSampleSize.expandList(tokens.map(\.value)) {
                try number(Token(value: $0), error)
            }
        }
        func vectors(_ args: [Token], _ error: AtLine) throws -> [[Double]] {
            let refs = try expandColumns(args)
            let columns = try refs.map { try find($0, in: sheet) }
            guard columns.contains(where: { $0 != nil }) else { return [try list(args, error)] }
            return try columns.map { column in
                guard let column, column.kind == .numeric, !column.sampleNumbers.isEmpty,
                      column.sampleNumbers.allSatisfy({ $0 != nil }) else { throw error }
                if !inputColumns.contains(column.name) { inputColumns.append(column.name) }
                return column.sampleNumbers.compactMap { $0 }
            }
        }
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ALTTESTPLAN.")
            let alias = ["STRESS": "STRESSES", "POWER": "LOGE"][clause.verb] ?? clause.verb
            guard !clause.tokens[0].quoted,
                  let key = words.first(where: { $0 == alias || $0.prefix(4) == alias }),
                  seen.insert(key).inserted else { throw error }
            switch key {
            case "EPTILE", "ERELIABILITY":
                guard target == nil, args.count == 1 else { throw error }
                let value = try number(args[0], error)
                target = key == "EPTILE" ? .percentile(value / 100) : .reliability(time: value)
            case "SAMPLE", "DLOWER", "DUPPER":
                guard calculation == nil else { throw error }
                let values = try list(args, error)
                if key == "SAMPLE" {
                    let sizes = values.compactMap { Int(exactly: $0) }
                    guard sizes.count == values.count else { throw error }
                    calculation = .standardErrors(sizes)
                } else {
                    calculation = .sampleSizes(precisions: values, bound: key == "DLOWER" ? .lower : .upper)
                }
            case "SHSCALE", "SETSHSCALE", "INTERCEPT", "SLOPE", "DSTRESS", "CONFIDENCE", "NBESTPLANS":
                guard args.count == 1 else { throw error }
                let value = try number(args[0], error)
                switch key {
                case "INTERCEPT": options.planning.intercept = value
                case "SLOPE": options.planning.slope = value
                case "DSTRESS": designStress = value
                case "CONFIDENCE": options.confidence = value / 100
                case "NBESTPLANS":
                    guard let count = Int(exactly: value) else { throw error }
                    bestCount = count
                default:
                    guard options.planning.shapeOrScale == nil else { throw error }
                    options.planning.shapeOrScale = value
                    options.planning.knownShapeOrScale = key == "SETSHSCALE"
                }
            case "INCRANGES":
                guard args.count <= 1 else { throw error }
                step = try args.first.map { try number($0, error) } ?? 0.05
            case "PTILE", "TIME", "STRESSES":
                let values = try list(args, error)
                guard (1...2).contains(values.count) else { throw error }
                if key == "PTILE" { percentiles = values }
                else if key == "TIME" { times = values }
                else { pointStresses = values }
            case "TSTRESSES": stresses = try vectors(args, error)
            case "ALLOCATIONS": allocations = try vectors(args, error).map { $0.map { $0 / 100 } }
            case "UPTIME", "UPFAIL", "ESITIMES", "EPITIMES", "ESILTIMES":
                guard censoring == nil else { throw error }
                censoring = (key, try list(args, error), error)
            case "NINSPECTIONS":
                let values = try list(args, error)
                let counts = values.compactMap { Int(exactly: $0) }
                guard counts.count == values.count else { throw error }
                inspectionCounts = counts
            case "TWOSIDED":
                guard args.isEmpty else { throw error }
                options.twoSided = true
            default:
                guard args.isEmpty else { throw error }
                if let dist = Plan.Distribution(rawValue: key), distribution == nil { distribution = dist }
                else if let mode = Plan.Relationship(rawValue: key), relationship == nil { relationship = mode }
                else { throw error }
            }
        }
        if let distribution { options.distribution = distribution }
        if let relationship { options.relationship = relationship }
        guard percentiles.count == times.count, times.count == pointStresses.count,
              let target, let calculation, let designStress, !stresses.isEmpty else {
            throw SigmaError.invalid("Укажите нагрузку нормального режима, испытательные нагрузки, параметр и тип расчёта. Сопоставьте PTILE, TIME и STRESS.")
        }
        options.planning.points = zip(percentiles.indices, percentiles).map {
            .init(probability: $1 / 100, time: times[$0], stress: pointStresses[$0])
        }
        guard allocations.count <= 1 || stresses.count == 1 || allocations.count == stresses.count,
              inspectionCounts == nil || (censoring?.key.hasPrefix("E") ?? false) else {
            throw SigmaError.invalid("Сопоставьте планы нагрузок, доли и цензурирование.")
        }
        let planCount = max(stresses.count, allocations.count)
        let designs = try (0..<planCount).map { index in
            let levels = stresses[stresses.count == 1 ? 0 : index]
            let fractions = allocations.isEmpty ? nil : allocations[allocations.count == 1 ? 0 : index]
            let schemes: [Plan.Censoring] = try censoring.map { inputs in
                let count = levels.count
                let values = inputs.values
                if inputs.key == "UPTIME" || inputs.key == "UPFAIL" {
                    guard values.count == count else { throw inputs.error }
                    return values.map {
                        inputs.key == "UPTIME" ? .rightTime([.init(value: $0, fraction: 1)])
                            : .rightFailures([.init(value: $0 / 100, fraction: 1)])
                    }
                }
                guard let inspections = inspectionCounts, inspections.count == 1 || inspections.count == count,
                      values.count == count * (inputs.key == "ESILTIMES" ? 2 : 1) else { throw inputs.error }
                return levels.indices.map { i in
                    let n = inspections[inspections.count == 1 ? 0 : i]
                    switch inputs.key {
                    case "ESITIMES": return .equalTime(count: n, last: values[i])
                    case "EPITIMES": return .equalFailures(count: n, total: values[i] / 100)
                    default: return .equalLogTime(count: n, first: values[i], last: values[i + count])
                    }
                }
            } ?? []
            return Plan.Design(stresses: levels, censoring: schemes, allocations: fractions)
        }
        let search = (step != nil || bestCount != nil)
            ? Plan.Search(step: step ?? 0.05, bestCount: bestCount ?? 3) : nil
        return try Plan.run(target: target, calculation: calculation, designStress: designStress, designs: designs,
                            search: search,
                            options: options, inputColumns: inputColumns, cancellation: cancellation)
    }

    private static func demonstrationTestPlan(_ command: Command, sheet: Worksheet,
                                              cancellation: () throws -> Void) throws -> DemonstrationTestPlan.Result {
        var options = DemonstrationTestPlan.Options()
        var distribution: DemonstrationTestPlan.Distribution?
        var assumed: Double?, goal: (kind: String, value: Double)?, goalTime: Double?
        var request: DemonstrationTestPlan.Request?
        var seen: Set<String> = []
        let words = ["SCLOCATION", "PTILE", "RELIABILITY", "TIME", "MTTF", "SAMPLE", "TTIME", "SHSCALE",
                     "CONFIDENCE", "GPOPGRAPH", "OVMAXFAILURES", "XMINIMUM", "XMAXIMUM"]
            + DemonstrationTestPlan.Distribution.allCases.map(\.rawValue)

        func number(_ token: Token, error: AtLine) throws -> Double {
            guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
            return value
        }
        func list(_ tokens: [Token], error: AtLine) throws -> [Double] {
            guard tokens.allSatisfy({ !$0.quoted }) else { throw error }
            return try ToleranceSampleSize.expandList(tokens.map(\.value)) {
                try number(Token(value: $0), error: error)
            }
        }
        func counts(_ values: [Double], error: AtLine) throws -> [Int] {
            let counts = values.compactMap(Int.init(exactly:))
            guard counts.count == values.count else { throw error }
            return counts
        }
        let mainError = AtLine(number: command.main.number, detail: "Укажите целые числа допустимых отказов после DTESTPLAN.")
        let failures = try counts(list(Array(command.main.tokens.dropFirst()), error: mainError), error: mainError)
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let arguments = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для DTESTPLAN.")
            guard !clause.tokens[0].quoted,
                  let key = words.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            switch key {
            case "SCLOCATION", "PTILE", "RELIABILITY", "MTTF":
                guard goal == nil, arguments.count == 1 else { throw error }
                goal = (key, try number(arguments[0], error: error))
            case "TIME", "SHSCALE", "CONFIDENCE", "XMINIMUM", "XMAXIMUM":
                guard arguments.count == 1 else { throw error }
                let value = try number(arguments[0], error: error)
                switch key {
                case "TIME": goalTime = value
                case "SHSCALE": assumed = value
                case "CONFIDENCE": options.confidence = value < 1 ? value : value / 100
                case "XMINIMUM": options.xMinimum = value
                default: options.xMaximum = value
                }
            case "SAMPLE", "TTIME":
                guard request == nil else { throw error }
                let values = try list(arguments, error: error)
                request = key == "SAMPLE" ? .sampleSizes(try counts(values, error: error)) : .testingTimes(values)
            case "GPOPGRAPH", "OVMAXFAILURES":
                guard arguments.isEmpty else { throw error }
                if key == "GPOPGRAPH" { options.showGraph = true }
                else { options.overlayFailures = true }
            default:
                guard arguments.isEmpty, distribution == nil,
                      let selected = DemonstrationTestPlan.Distribution(rawValue: key) else { throw error }
                distribution = selected
            }
        }
        if let distribution { options.distribution = distribution }
        if options.distribution == .exponential {
            guard assumed == nil else {
                throw SigmaError.invalid("Для EXPONENTIAL параметр SHSCALE не задаётся.")
            }
        } else {
            guard let assumed else { throw SigmaError.invalid("Укажите параметр распределения SHSCALE.") }
            options.assumedParameter = assumed
        }
        guard let goal, let request else {
            throw SigmaError.invalid("Укажите цель испытания и список SAMPLE или TTIME.")
        }
        guard options.showGraph || (!options.overlayFailures && options.xMinimum == nil && options.xMaximum == nil) else {
            throw SigmaError.invalid("Для параметров графика укажите GPOPGRAPH.")
        }
        let target: DemonstrationTestPlan.Goal
        switch goal.kind {
        case "PTILE", "RELIABILITY":
            guard let goalTime else { throw SigmaError.invalid("Для PTILE и RELIABILITY укажите TIME.") }
            target = goal.kind == "PTILE" ? .percentile(probability: goal.value / 100, time: goalTime)
                : .reliability(probability: goal.value, time: goalTime)
        default:
            guard goalTime == nil else { throw SigmaError.invalid("TIME задаётся с PTILE или RELIABILITY.") }
            target = goal.kind == "MTTF" ? .meanTime(goal.value) : .parameter(goal.value)
        }
        return try DemonstrationTestPlan.run(goal: target, maxFailures: failures, request: request,
                                             options: options, cancellation: cancellation)
    }

    private static func testPower(_ command: Command, sheet: inout Worksheet,
                                  cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let clauses = command.subcommands.filter { !$0.tokens.isEmpty }
        guard command.main.tokens.count == 1, let first = clauses.first, first.tokens.count == 1, !first.tokens[0].quoted,
              let method = TestPower.Method(rawValue: first.verb) ?? (first.verb == "TPAI" ? .paired : nil) else {
            throw SigmaError.invalid("После POWER укажите TTWO, TPAIRED или PTWO.")
        }
        var reference: Double?
        var alpha = 0.05
        var alternative = Alternative.twoSided
        var sizes: [Int] = [], extraSizes: [Int] = []
        var effects: [Double] = [], targets: [Double] = []
        var drawCurve = false
        var writes: [(key: String, column: Token)] = []
        var used = Set<String>()
        let referenceKey = method == .proportions ? "PBASELINE" : "SIGMA"
        let effectKey = method == .proportions ? "PCOMPARE" : "DIFFERENCE"
        let storeEffect = method == .proportions ? "SPCOMPARE" : "SDIFFERENCE"
        let keys = ["ALPHA", "ALTERNATIVE", "SAMPLE", "POWER", "GPCURVE", "NSIZE", "SSAMPLE", "SPOWER",
                    referenceKey, effectKey, storeEffect]
        for clause in clauses.dropFirst() {
            let args = Array(clause.tokens.dropFirst())
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для POWER \(method.rawValue).")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw invalid }
            func number(_ token: Token) throws -> Double {
                guard !token.quoted, let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
                return value
            }
            switch key {
            case "ALPHA", "ALTERNATIVE", referenceKey:
                guard args.count == 1 else { throw invalid }
                let value = try number(args[0])
                if key == "ALPHA" { alpha = value }
                else if key == referenceKey { reference = value }
                else {
                    guard (-1...1).contains(value), Int(exactly: value) != nil else { throw invalid }
                    alternative = value == 0 ? .twoSided : (value < 0 ? .less : .greater)
                }
            case "SAMPLE", "NSIZE", "POWER", effectKey:
                guard args.allSatisfy({ !$0.quoted }) else { throw invalid }
                let values = try ToleranceSampleSize.expandList(args.map(\.value)) { try number(Token(value: $0)) }
                if key == "POWER" { targets = values }
                else if key == effectKey { effects = values }
                else {
                    let integers = values.compactMap(Int.init(exactly:))
                    guard integers.count == values.count else { throw invalid }
                    if key == "SAMPLE" { sizes = integers }
                    else { extraSizes = integers }
                }
            case "GPCURVE":
                guard args.isEmpty else { throw invalid }
                drawCurve = true
            default:
                guard args.count == 1 else { throw invalid }
                writes.append((key, args[0]))
            }
        }
        guard let reference else { throw SigmaError.invalid("Для \(method.rawValue) требуется \(referenceKey).") }
        let result = try TestPower.calculate(method: method, reference: reference, alpha: alpha, alternative: alternative,
                                             sizes: sizes, effects: effects, targets: targets, draw: drawCurve || !extraSizes.isEmpty,
                                             additionalSizes: extraSizes, cancellation: cancellation)
        var report = result.report(in: sheet)
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        let ids = try writes.map { try destination($0.column, in: &sheet) }
        if !ids.isEmpty {
            let columns = writes.map { write in
                let values = result.rows.map { row -> Cell in
                    switch write.key {
                    case "SSAMPLE": .number(Double(row.size))
                    case "SPOWER": .number(row.power)
                    default: .number(row.effect)
                    }
                }
                return Column(id: "", name: write.key, kind: .numeric, values: values)
            }
            try sheet.storeAnalysisColumns(columns, replacing: ids)
        }
        return ([report], ids.last)
    }

    private static func toleranceSampleSize(_ command: Command, sheet: inout Worksheet,
                                            cancellation: () throws -> Void) throws -> (ToleranceSampleSize.Result, String?) {
        guard command.main.tokens.count == 1 else {
            throw SigmaError.invalid("Укажите параметры SSTI в подкомандах.")
        }
        var options = ToleranceSampleSize.Options()
        var sections: Set<ToleranceSampleSize.Section> = [], used: Set<String> = []
        var input: (kind: String, values: [Double])?
        var writes: [(String, Token)] = []
        let keywords = ["SAMPLE", "MERROR", "MPPERCENT", "CONFIDENCE", "PPERCENT", "MEPROB", "ITYPE",
                        "TMETHOD", "TRESULTS", "SMERROR", "SNPMERROR", "SSAMPLE", "SNPSAMPLE"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для SSTI.")
            guard !clause.tokens[0].quoted,
                  let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            switch key {
            case "SAMPLE", "MERROR", "MPPERCENT":
                guard input == nil, args.allSatisfy({ !$0.quoted }) else { throw error }
                let values = try ToleranceSampleSize.expandList(args.map(\.value)) { literal in
                    guard let value = try scalarArgument(Token(value: literal), sheet: sheet) else { throw error }
                    return value
                }
                input = (key, values)
            case "CONFIDENCE", "PPERCENT", "MEPROB", "ITYPE":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                if key == "CONFIDENCE" { options.confidence = confidence(value) }
                else if key == "PPERCENT" { options.coverage = confidence(value) }
                else if key == "MEPROB" { options.errorProbability = value }
                else {
                    guard let raw = Int(exactly: value), let side = ToleranceIntervals.Side(rawValue: raw) else { throw error }
                    options.side = side
                }
            case "TMETHOD", "TRESULTS":
                guard args.isEmpty, let section = ToleranceSampleSize.Section(rawValue: key) else { throw error }
                sections.insert(section)
            default:
                guard args.count == 1 else { throw error }
                writes.append((key, args[0]))
            }
        }
        guard let input else { throw SigmaError.invalid("Укажите SAMPLE, MERROR или MPPERCENT.") }
        if !sections.isEmpty { options.sections = sections }
        let request: ToleranceSampleSize.Request
        if input.kind == "SAMPLE" {
            let counts = input.values.compactMap(Int.init(exactly:))
            guard counts.count == input.values.count else { throw SigmaError.invalid("Размеры выборки должны быть целыми.") }
            request = .sampleSizes(counts)
        } else {
            request = .maximumCoverages(input.values.map { $0 / 100 + (input.kind == "MERROR" ? options.coverage : 0) })
        }
        let result = try ToleranceSampleSize.plan(request, options: options, cancellation: cancellation)
        let ids = try writes.map { try destination($0.1, in: &sheet) }
        if !ids.isEmpty {
            let columns = writes.map { key, _ in
                let sizes = key == "SSAMPLE" || key == "SNPSAMPLE"
                let normal = key == "SSAMPLE" || key == "SMERROR"
                let values = result.rows.map { row -> Cell in
                    let estimate = normal ? row.normal : row.nonparametric
                    if sizes { return estimate.sampleSize.map { .number(Double($0)) } ?? .missing }
                    return estimate.maximumCoverage.map { .number(($0 - options.coverage) * 100) } ?? .missing
                }
                return Column(id: "", name: key, kind: .numeric, values: values)
            }
            try sheet.storeAnalysisColumns(columns, replacing: ids)
        }
        return (result, ids.last)
    }

    private static func toleranceIntervals(_ command: Command, nonnormal: Bool, sheet: inout Worksheet,
                                           cancellation: () throws -> Void) throws -> ([ToleranceIntervals.Result], String?) {
        var options = ToleranceIntervals.Options()
        options.distribution = nonnormal ? .weibull : nil
        let main = Array(command.main.tokens.dropFirst())
        let keys = ["CONFIDENCE", "PPERCENT", "ITYPE", "GTIPLOT", "SPTLIMITS", "SNPTLIMITS", "STFACTOR"]
            + ToleranceIntervals.Section.allCases.filter { nonnormal || $0 != .estimates }.map(\.rawValue)
            + (nonnormal ? ToleranceIntervals.distributions.map(\.rawValue) + ["NOPARA"] : [])
        var used = Set<String>(), sections = Set<ToleranceIntervals.Section>()
        var distributionSpecified = false
        var outputs: [(String, [Token])] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(command.main.verb).")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            switch key {
            case "CONFIDENCE", "PPERCENT", "ITYPE":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                if key == "CONFIDENCE" { options.confidence = value / 100 }
                else if key == "PPERCENT" { options.coverage = value < 0.999999 ? value : value / 100 }
                else {
                    guard let raw = Int(exactly: value), let side = ToleranceIntervals.Side(rawValue: raw) else { throw error }
                    options.side = side
                }
            case "SPTLIMITS", "SNPTLIMITS", "STFACTOR":
                outputs.append((key, args))
            case "GTIPLOT":
                guard args.isEmpty else { throw error }
            default:
                guard args.isEmpty else { throw error }
                if let section = ToleranceIntervals.Section(rawValue: key) {
                    sections.insert(section)
                } else {
                    guard !distributionSpecified else { throw error }
                    distributionSpecified = true
                    options.distribution = CapabilityDistribution(rawValue: key)
                    options.distributionFreeOnly = key == "NOPARA"
                }
            }
        }
        if !sections.isEmpty { options.sections = sections }
        options.plot = sections.isEmpty || used.contains("GTIPLOT")
        let summary = !nonnormal && main.count == 3 ? try main.compactMap { try scalarArgument($0, sheet: sheet) } : []
        let results: [ToleranceIntervals.Result]
        if summary.count == 3 {
            let count = try seriesInteger(main[0], sheet: sheet)
            results = [try ToleranceIntervals.fit(count: count, mean: summary[1], sigma: summary[2], options: options,
                                                 cancellation: cancellation)]
        } else {
            let args = try expandColumns(main)
            guard !args.isEmpty else { throw SigmaError.invalid("Укажите один или несколько числовых столбцов.") }
            results = try args.map { try ToleranceIntervals.fit(column($0, in: sheet), options: options, cancellation: cancellation) }
        }
        var ids: [String] = [], columns: [Column] = []
        func store(_ name: String, _ values: [Double?], _ token: Token) throws {
            ids.append(try destination(token, in: &sheet))
            columns.append(Column(id: "", name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing }))
        }
        for (key, args) in outputs {
            if key == "STFACTOR" {
                guard args.count == 1, !options.distributionFreeOnly else {
                    throw SigmaError.invalid("Для STFACTOR укажите один столбец и параметрический метод.")
                }
                try store("Коэффициент k", results.map { $0.lowerFactor ?? $0.upperFactor }, args[0])
            } else {
                let intervals = key == "SPTLIMITS" ? results.compactMap(\.parametric) : results.compactMap(\.nonparametric)
                guard intervals.count == results.count, args.count == (options.side == .both ? 2 : 1) else {
                    throw SigmaError.invalid("Проверьте число столбцов и наличие границ для \(key).")
                }
                if options.side != .upper { try store("\(key) · нижняя граница", intervals.map(\.lower), args[0]) }
                if options.side != .lower { try store("\(key) · верхняя граница", intervals.map(\.upper), args[args.count - 1]) }
            }
        }
        if !columns.isEmpty { try sheet.storeAnalysisColumns(columns, replacing: ids) }
        return (results, ids.last)
    }

    private static func definitiveScreeningDesign(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> (ResponseSurfaceDesign.Plan, Int) {
        func integer(_ token: Token) throws -> Int? {
            try scalarArgument(token, sheet: sheet).flatMap { Int(exactly: $0) }
        }
        let syntax = AtLine(number: command.main.number, detail: "Для DSDESIGN укажите от 2 до 48 факторов.")
        guard command.main.tokens.count == 2, let count = try integer(command.main.tokens[1]),
              (2...48).contains(count) else { throw syntax }
        var options = ResponseSurfaceDesign.Options(kind: .definitiveScreening, factors: [])
        var names = Array(DefinitiveScreeningDesign.factorNames.prefix(count))
        var levels = Array(repeating: [Cell.number(-1), .number(1)], count: count).flatMap { $0 }
        var brief = 2
        let keys = ["BLOCKS", "BRIEF", "FNAME", "LEVELS", "RANDOMIZE", "REPLICATES"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для DSDESIGN.")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.first(where: { $0 == clause.verb || (clause.verb.count == 4 && $0.hasPrefix(clause.verb)) })
            else { throw error }
            func whole() throws -> Int {
                guard args.count == 1, let value = try integer(args[0]) else { throw error }
                return value
            }
            switch key {
            case "BLOCKS": options.blocks = try whole()
            case "REPLICATES": options.replicates = try whole()
            case "BRIEF":
                brief = try whole()
                guard (0...3).contains(brief) else { throw error }
            case "FNAME":
                guard args.count == count, args.allSatisfy(\.quoted) else { throw error }
                names = args.map(\.value)
            case "LEVELS":
                guard args.count == 2 * count else { throw error }
                levels = try args.map { token in
                    if token.quoted { return .text(token.value) }
                    guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                    return .number(value)
                }
            case "RANDOMIZE":
                options.seed = args.isEmpty ? nil : try whole()
                guard options.seed.map({ $0 > 0 }) ?? true else { throw error }
                options.randomize = true
            default: throw error
            }
        }
        options.factors = names.enumerated().map { index, name in
            .init(name, low: levels[2 * index], high: levels[2 * index + 1])
        }
        return (try ResponseSurfaceDesign.make(options, cancellation: cancellation), brief)
    }

    private static func responseSurfaceDesign(_ command: Command, kind: ResponseSurfaceAnalysis.Kind, sheet: Worksheet,
                                              cancellation: () throws -> Void) throws -> (ResponseSurfaceDesign.Plan, Bool, Int) {
        let syntax = AtLine(number: command.main.number, detail: "Укажите число непрерывных и, при необходимости, категориальных факторов.")
        let main = Array(command.main.tokens.dropFirst())
        func integer(_ token: Token) throws -> Int? {
            try scalarArgument(token, sheet: sheet).flatMap { Int(exactly: $0) }
        }
        guard (1...2).contains(main.count), let count = try integer(main[0]), (2...10).contains(count) else { throw syntax }
        let categories = try main.count == 2 ? integer(main[1]) : 0
        guard let categories, categories >= 0, categories <= 15 - count else { throw syntax }
        var options = ResponseSurfaceDesign.Options(kind: kind, factors: [])
        var categoricalCounts = Array(repeating: 2, count: categories)
        var names = Array(TwoLevelFactorial.letters.prefix(count + categories))
        var levels: [Cell]?, categoricalLevels: [Cell]?
        var brief = 2, save = false
        var seen = Set<String>()
        let keys = ["ALPHA", "BLOCKS", "BRIEF", "CENTER", "CLEVELS", "CNUM", "DESIGN", "EIGHTH",
                    "HALF", "INSCRIBE", "LEVELS", "NAMES", "QUARTER", "RANDOMIZE", "RBLOCK", "REPS"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let word = clause.verb == "CLEVEL" ? "CLEVELS" : clause.verb
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(command.main.verb).")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.first(where: { $0 == word || (word.count == 4 && $0.hasPrefix(word)) }),
                  seen.insert(key).inserted else { throw error }
            func argument() throws -> Token {
                guard args.count == 1, let token = args.first else { throw error }
                return token
            }
            func whole() throws -> Int {
                guard let value = try integer(argument()) else { throw error }
                return value
            }
            func inputs(expected: Int?, text: Bool) throws -> [Cell] {
                if args.count == 1 {
                    let source = try column(args[0], in: sheet)
                    let values = Array(source.values.prefix(source.dataRowCount))
                    guard (text || source.kind == .numeric), expected.map({ $0 == values.count }) ?? true else { throw error }
                    return values
                }
                guard !args.isEmpty, expected.map({ $0 == args.count }) ?? true else { throw error }
                return try args.map { token in
                    if token.quoted && text { return .text(token.value) }
                    guard let number = try scalarArgument(token, sheet: sheet) else { throw error }
                    return .number(number)
                }
            }
            switch key {
            case "HALF", "QUARTER", "EIGHTH":
                guard args.isEmpty, options.fraction == nil, kind == .centralComposite else { throw error }
                options.fraction = key == "HALF" ? 2 : key == "QUARTER" ? 4 : 8
            case "CENTER":
                let allowed = kind == .boxBehnken ? 1 : 2
                guard (1...allowed).contains(args.count), let first = try integer(args[0]) else { throw error }
                options.centerPoints = first
                if args.count == 2 {
                    guard let second = try integer(args[1]) else { throw error }
                    options.axialCenterPoints = second
                }
            case "ALPHA":
                guard kind == .centralComposite, let value = try scalarArgument(argument(), sheet: sheet) else { throw error }
                options.alpha = value
            case "BLOCKS": options.blocks = try whole()
            case "REPS": options.replicates = try whole()
            case "BRIEF":
                brief = try whole()
                guard (0...3).contains(brief) else { throw error }
            case "DESIGN", "RBLOCK", "INSCRIBE":
                guard args.isEmpty else { throw error }
                if key == "DESIGN" { save = true }
                if key == "RBLOCK" { options.blockOnReplicates = true }
                if key == "INSCRIBE" { options.inscribed = true }
            case "RANDOMIZE":
                guard args.count <= 1 else { throw error }
                if let token = args.first {
                    guard let seed = try integer(token) else { throw error }
                    options.seed = seed
                }
                options.randomize = true
            case "NAMES":
                guard save, args.count == names.count, args.allSatisfy(\.quoted) else { throw error }
                names = args.map(\.value)
            case "LEVELS": levels = try inputs(expected: 2 * count, text: false)
            case "CNUM":
                guard categories > 0, args.count == categories else { throw error }
                categoricalCounts = try args.map { token in
                    guard let size = try integer(token), (2...100).contains(size) else { throw error }
                    return size
                }
            case "CLEVELS":
                guard categories > 0 else { throw error }
                categoricalLevels = try inputs(expected: nil, text: true)
            default: throw error
            }
        }
        if kind == .centralComposite, options.blocks > 1, options.centerPoints != nil, options.axialCenterPoints == nil {
            throw AtLine(number: command.main.number, detail: "Для плана с блоками укажите в CENTER число точек в кубе и осевом блоке.")
        }
        guard categoricalLevels.map({ $0.count == categoricalCounts.reduce(0, +) }) ?? true else { throw syntax }
        options.factors = (0..<count).map { index in
            .init(names[index], low: levels?[index * 2] ?? .number(-1), high: levels?[index * 2 + 1] ?? .number(1))
        }
        var offset = 0
        for (index, size) in categoricalCounts.enumerated() {
            let cells = categoricalLevels.map { Array($0[offset..<(offset + size)]) } ?? (1...size).map { .text(String($0)) }
            options.categorical.append(.init(names[count + index], levels: cells))
            offset += size
        }
        return (try ResponseSurfaceDesign.make(options, cancellation: cancellation), save, brief)
    }

    private static func fittedLine(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (AnalysisRun, GraphExport?, String?) {
        typealias Format = GraphExport.RasterFormat
        let syntax = AtLine(number: command.main.number, detail: "Для FITLINE укажите столбцы отклика и одного предиктора.")
        guard command.main.tokens.count == 3 else { throw syntax }
        let source = sheet
        let response = try column(command.main.tokens[1], in: sheet)
        let predictor = try column(command.main.tokens[2], in: sheet)
        var options = FittedLine.Options()
        var variables: [Column] = []
        var outputs: [(String, Token)] = []
        let outputKeys = ["FITS", "BFITS", "RESIDUALS", "BRESIDUALS", "COEFFICIENTS"]
        let flags = ["LOGX", "LOGY", "XSCALE", "YSCALE", "CI", "PI", "GFOURPACK"]
        let keys = flags + outputKeys + FittedLine.Diagnostic.allCases.map(\.rawValue) + Format.allCases.map(\.rawValue)
            + ["POLY", "RTYPE", "CONFIDENCE", "GVARIABLE", "GSAVE", "RESOLUTION", "TITLE", "WTITLE"]
        var seen = Set<String>()
        var file: String?, format: Format?, dpi: Double?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для FITLINE.")
            let args = Array(clause.tokens.dropFirst())
            guard clause.tokens.first?.quoted == false,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            if flags.contains(key), !args.isEmpty { throw error }
            if outputKeys.contains(key) {
                guard args.count == 1 else { throw error }
                outputs.append((key, args[0]))
                continue
            }
            if let diagnostic = FittedLine.Diagnostic(rawValue: key) {
                guard args.isEmpty else { throw error }
                options.diagnostics.insert(diagnostic)
                continue
            }
            if let raster = Format(rawValue: key) {
                guard args.isEmpty, format == nil else { throw error }
                format = raster
                continue
            }
            switch key {
            case "LOGX": options.logX = true
            case "LOGY": options.logY = true
            case "XSCALE": options.logXScale = true
            case "YSCALE": options.logYScale = true
            case "CI": options.showConfidence = true
            case "PI": options.showPrediction = true
            case "GFOURPACK": options.fourPack = true
            case "GVARIABLE":
                variables = try expandColumns(args).map { try column($0, in: sheet) }
                guard !variables.isEmpty else { throw error }
            case "POLY", "RTYPE", "CONFIDENCE", "RESOLUTION":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                switch key {
                case "POLY":
                    guard let degree = Int(exactly: value).flatMap(FittedLine.Degree.init(rawValue:)) else { throw error }
                    options.degree = degree
                case "RTYPE":
                    guard let residual = Int(exactly: value).flatMap(FittedLine.Residual.init(rawValue:)) else { throw error }
                    options.residual = residual
                case "CONFIDENCE":
                    guard value > 0, value < 100 else { throw error }
                    options.confidence = value / 100
                default:
                    guard (36...600).contains(value) else { throw error }
                    dpi = value
                }
            case "TITLE", "WTITLE":
                guard args.count == 1, args[0].quoted else { throw error }
                if key == "TITLE" { options.graphTitle = args[0].value }
                else { options.windowTitle = args[0].value }
            case "GSAVE":
                if args.isEmpty { file = "Minitab" }
                else {
                    guard args.count == 1 else { throw error }
                    if args[0].quoted { file = args[0].value }
                    else if let id = try SessionCalculator.constantID(args[0]) { file = sheet.constants?[id]?.text }
                    guard let file, !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw error }
                }
            default: throw error
            }
        }
        if !options.logY, outputs.contains(where: { $0.0 == "BFITS" || $0.0 == "BRESIDUALS" }) {
            throw SigmaError.invalid("Для BFITS или BRESIDUALS укажите LOGY.")
        }
        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty { format = Format.allCases.first(where: { $0.matches(suffix) }) }
            guard suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Согласуйте расширение файла GSAVE с форматом графика.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Для формата или разрешения графика укажите GSAVE.")
        }
        let result = try FittedLine.fit(response: response, predictor: predictor, options: options, residualVariables: variables,
                                        cancellation: cancellation)
        let destinations = try outputs.map { try destination($0.1, in: &sheet) }
        guard Set(destinations).count == destinations.count else {
            throw SigmaError.invalid("Выберите разные выходные столбцы.")
        }
        let columns = try outputs.map { key, _ in
            var values = Array(repeating: Cell.missing, count: sheet.rowCount)
            if key == "COEFFICIENTS" {
                values.replaceSubrange(0..<result.coefficients.count, with: result.coefficients.map(Cell.number))
            } else {
                for observation in result.fit.observations {
                    if observation.row.isMultiple(of: 2048) { try cancellation() }
                    let index = observation.row - 1
                    let value: Double
                    switch key {
                    case "FITS": value = observation.fitted
                    case "RESIDUALS": value = observation.residual
                    case "BFITS": value = try FittedLine.backTransform(observation.fitted, logarithm: true)
                    default:
                        let fitted = try FittedLine.backTransform(observation.fitted, logarithm: true)
                        value = (response.values[index].number ?? 0) - fitted
                    }
                    guard value.isFinite else { throw Statistics.rangeError }
                    values[index] = .number(value)
                }
            }
            return Column(id: key, name: key, kind: .numeric, values: values,
                          storedRowCount: key == "COEFFICIENTS" ? result.coefficients.count : nil)
        }
        if !columns.isEmpty { try sheet.storeNumericColumns(columns, replacing: destinations) }
        let export = file.map { GraphExport(path: $0, plot: .fittedLine(result, format: format ?? .png, dpi: dpi)) }
        var report = result.report(in: source, sourceColumns: [response.id, predictor.id] + variables.map(\.id))
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return (report, export, destinations.last)
    }

    private static func bestSubsets(_ command: Command, sheet: Worksheet, defaultConstant: Bool,
                                    cancellation: () throws -> Void) throws -> AnalysisRun {
        let syntax = AtLine(number: command.main.number, detail: "Для BREG укажите C отклика и столбцы предикторов.")
        let arguments = command.main.tokens.dropFirst()
        guard let responseToken = arguments.first, arguments.count >= 2 else { throw syntax }
        let response = try column(responseToken, in: sheet)
        let predictors = try expandColumns(Array(arguments.dropFirst())).map { try column($0, in: sheet) }
        var options = BestSubsetsRegression.Options()
        options.includeConstant = defaultConstant
        var seen = Set<String>()
        let allowed = ["INCLUDE", "NVARS", "BEST", "CONSTANT", "NOCONSTANT", "NOWARN", "TEXPAND"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для BREG.")
            guard clause.tokens.first?.quoted == false,
                  let key = allowed.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            switch key {
            case "INCLUDE":
                let included = try expandColumns(args).map { try column($0, in: sheet).id }
                guard !included.isEmpty, Set(included).count == included.count else { throw error }
                options.required = Set(included)
            case "NVARS", "BEST":
                guard !args.isEmpty, args.count <= (key == "BEST" ? 1 : 2) else { throw error }
                let numbers = try args.map { token in
                    guard let value = try scalarArgument(token, sheet: sheet), let exact = Int(exactly: value) else { throw error }
                    return exact
                }
                if key == "BEST" {
                    options.best = numbers[0]
                } else {
                    options.minimum = numbers[0]
                    options.maximum = numbers.last
                }
            case "CONSTANT", "NOCONSTANT":
                guard args.isEmpty, !seen.isSuperset(of: ["CONSTANT", "NOCONSTANT"]) else { throw error }
                options.includeConstant = key == "CONSTANT"
            case "TEXPAND", "NOWARN":
                guard args.isEmpty else { throw error }
                if key == "TEXPAND" { options.expanded = true }
            default: throw error
            }
        }
        var report = try BestSubsetsRegression.fit(response: response, predictors: predictors, options: options,
                                                  cancellation: cancellation).report(in: sheet)
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return report
    }

    private static func glmNesting(_ tokens: [Token], in sheet: Worksheet, error: AtLine) throws -> [RegressionNesting] {
        var nested: [RegressionNesting] = []
        var position = 0
        func matches(_ symbol: String) -> Bool {
            position < tokens.count && !tokens[position].quoted && tokens[position].value == symbol
        }
        while position < tokens.count {
            let child = try column(tokens[position], in: sheet)
            position += 1
            guard matches("(") else { throw error }
            position += 1
            var parents: [String] = []
            while position < tokens.count, !matches(")") {
                guard !matches("(") else { throw error }
                parents.append(try column(tokens[position], in: sheet).id)
                position += 1
            }
            guard matches(")"), !parents.isEmpty else { throw error }
            position += 1
            nested.append(RegressionNesting(child.id, within: parents))
        }
        guard !nested.isEmpty else { throw error }
        return nested
    }

    private static func mixedEffects(_ command: Command, sheet: inout Worksheet,
                                     cancellation: () throws -> Void) throws -> ([AnalysisRun], String?) {
        let syntax = AtLine(number: command.main.number, detail: "Для REML укажите RESPONSE, RANDOM, CATEGORICAL и TERMS.")
        guard command.main.tokens.count == 1 else { throw syntax }
        var response: Column?, weights: Column?
        var continuous: [Column] = [], categorical: [Column] = [], random: [Column] = []
        var terms: [RegressionTerm]?, nesting: [RegressionNesting] = []
        var means: [RegressionTerm] = []
        var confidence = 0.95, interval = PredictionIntervalKind.twoSided
        var seen = Set<String>(), diagnostics: [String: Int] = [:]
        var outputs: [(String, Token)] = [], matrices: [(String, Int)] = []
        let columnOutputs = ["FITS", "RESIDUALS", "SRESIDUALS", "CFITS", "CRESIDUALS", "CSRESIDUALS",
                             "VARCOMP", "COEFFICIENTS", "BLUP", "SMEANS"]
        let tableOptions = ["TMETHOD", "TFACTOR", "TVARIANCE", "TFIXEDEFFECT", "TSUMMARY", "TCOEFFICIENTS", "TRANDOM", "TCOVARIANCE", "TMEANS", "NODEFAULT"]
        let options = columnOutputs + tableOptions + ["RESPONSE", "CONTINUOUS", "CATEGORICAL", "TERMS", "NESTED", "RANDOM",
                        "WEIGHT", "REML", "MLE", "SATTERTHWAITE", "KENWARDROGER", "CONFIDENCE", "ITYPE", "TDIAGNOSTICS", "TCONDITIONAL",
                        "XMATRIX", "ZMATRIX", "COVARIANCE", "FIXCOV", "MEANS"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для REML.")
            guard clause.tokens.first?.quoted == false,
                  let key = options.first(where: { $0 == clause.verb }) ?? options.first(where: { $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            func one() throws -> Token {
                guard args.count == 1 else { throw error }
                return args[0]
            }
            switch key {
            case "RESPONSE", "WEIGHT":
                let input = try column(one(), in: sheet)
                if key == "RESPONSE" {
                    response = input.kind == .dateSerial ? Column(id: input.id, name: input.name, kind: .numeric, values: input.values) : input
                } else { weights = input }
            case "CONTINUOUS", "CATEGORICAL", "RANDOM":
                let columns = try expandColumns(args).map { try column($0, in: sheet) }
                guard !columns.isEmpty, Set(columns.map(\.id)).count == columns.count else { throw error }
                if key == "RANDOM" { random = columns }
                if key == "CATEGORICAL" { categorical = columns }
                if key == "CONTINUOUS" {
                    guard columns.allSatisfy({ $0.kind != .text }) else { throw error }
                    continuous = columns.map { Column(id: $0.id, name: $0.name, kind: .numeric, values: $0.values) }
                }
            case "TERMS": terms = try modelTerms(args, sheet: sheet, error: error)
            case "MEANS":
                means = try modelTerms(args, sheet: sheet, error: error)
                guard !means.isEmpty else { throw error }
            case "NESTED": nesting = try glmNesting(args, in: sheet, error: error)
            case "CONFIDENCE":
                guard let level = try scalarArgument(one(), sheet: sheet), level > 0, level < 100 else { throw error }
                confidence = level / 100
            case "ITYPE":
                guard let value = try scalarArgument(one(), sheet: sheet), let id = Int(exactly: value),
                      let type = PredictionIntervalKind(rawValue: id) else { throw error }
                interval = type
            case "TDIAGNOSTICS", "TCONDITIONAL":
                guard let flag = try scalarArgument(one(), sheet: sheet), flag == 0 || flag == 1 else { throw error }
                diagnostics[key] = Int(flag)
            case "XMATRIX", "ZMATRIX", "COVARIANCE", "FIXCOV":
                guard let id = try matrixNumber(one(), in: sheet), !matrices.contains(where: { $0.1 == id }) else { throw error }
                matrices.append((key, id))
            case "REML", "MLE", "SATTERTHWAITE", "KENWARDROGER":
                guard args.isEmpty, !seen.isSuperset(of: ["REML", "MLE"]),
                      !seen.isSuperset(of: ["SATTERTHWAITE", "KENWARDROGER"]) else { throw error }
            default:
                if columnOutputs.contains(key) { outputs.append((key, try one())) }
                else if !args.isEmpty { throw error }
            }
        }
        guard let response, let terms, !random.isEmpty else { throw syntax }
        if means.isEmpty, seen.contains("SMEANS") || seen.contains("TMEANS") {
            throw SigmaError.invalid("Укажите члены модели в MEANS перед использованием TMEANS или SMEANS.")
        }
        let factors = Set(categorical.map(\.id)), randomIDs = Set(random.map(\.id)), continuousIDs = Set(continuous.map(\.id))
        guard randomIDs.isSubset(of: factors), continuousIDs.isDisjoint(with: factors),
              !factors.union(continuousIDs).contains(response.id), Set(nesting.map(\.predictorID)).count == nesting.count,
              nesting.allSatisfy({ factors.contains($0.predictorID) && Set($0.parentIDs).isSubset(of: factors) }),
              terms.allSatisfy({ Set($0.predictorIDs).isSubset(of: factors.union(continuousIDs)) }) else {
            throw AtLine(number: command.main.number, detail: "В TERMS и NESTED используйте объявленные факторы и ковариаты.")
        }
        let parents = Dictionary(uniqueKeysWithValues: nesting.map { ($0.predictorID, $0.parentIDs) })
        let categoricalByID = Dictionary(uniqueKeysWithValues: categorical.map { ($0.id, $0) })
        let effects = random.map { MixedEffectsModel.RandomIntercept($0, within: (parents[$0.id] ?? []).compactMap { categoricalByID[$0] }) }
        let fixedNesting = nesting.filter { !randomIDs.contains($0.predictorID) }
        var fixedTerms = terms.filter { Set($0.predictorIDs).isDisjoint(with: randomIDs) }
        var randomTerms = terms.filter { !Set($0.predictorIDs).isDisjoint(with: randomIDs) }
        for item in fixedNesting where !fixedTerms.contains(RegressionTerm([item.predictorID])) {
            fixedTerms.append(RegressionTerm([item.predictorID]))
        }
        for column in random where parents[column.id] != nil && !randomTerms.contains(RegressionTerm([column.id])) {
            randomTerms.append(RegressionTerm([column.id]))
        }
        // Preserve session scripts that listed the random intercepts only in RANDOM.
        if randomTerms.isEmpty { randomTerms = random.map { RegressionTerm([$0.id]) } }
        let used = Set((fixedTerms + randomTerms).flatMap(\.predictorIDs) + nesting.flatMap(\.parentIDs))
        let fixed = (categorical + continuous).filter { used.contains($0.id) && !randomIDs.contains($0.id) }
        let result = try MixedEffectsModel.fit(response: response, fixed: fixed, categorical: factors, random: effects,
                                              estimation: seen.contains("MLE") ? .ml : .reml, confidence: confidence,
                                              explicitTerms: fixedTerms, fixedNesting: fixedNesting, weights: weights,
                                              interval: interval, fixedEffectMethod: seen.contains("SATTERTHWAITE") ? .satterthwaite : .kenwardRoger,
                                              randomTerms: randomTerms, meanTerms: means, cancellation: cancellation)
        let source = sheet
        let model = result.predictionModel
        let columns: [Column] = outputs.map { key, _ in
            var values: [Cell]
            switch key {
            case "VARCOMP": values = result.variances.map { .number($0.variance) }
            case "COEFFICIENTS": values = result.coefficients.map { .number($0.value) }
            case "BLUP": values = model?.randomPredictions.map { .number($0.estimate) } ?? []
            case "SMEANS": values = (result.fittedMeans ?? []).map { .number($0.value) }
            default:
                values = Array(repeating: .missing, count: source.rowCount)
                for row in result.observations {
                    let value: Double? = switch key {
                    case "FITS": row.marginalFit
                    case "CFITS": row.conditionalFit
                    case "RESIDUALS": row.observed - row.marginalFit
                    case "CRESIDUALS": row.observed - row.conditionalFit
                    case "SRESIDUALS": row.marginalStandardized
                    default: row.conditionalStandardized
                    }
                    values[row.row - 1] = value.map(Cell.number) ?? .missing
                }
            }
            return Column(id: key, name: key, kind: .numeric, values: values, storedRowCount: values.count)
        }
        var stored: [String] = []
        if let length = columns.map({ $0.values.count }).max() {
            let padded = columns.map { column in
                var result = column
                result.values += Array(repeating: .missing, count: length - column.values.count)
                return result
            }
            stored = try store(padded, in: &sheet, at: outputs.map(\.1)[...])
        }
        for (key, id) in matrices {
            guard let model else { throw Statistics.rangeError }
            let columns: [Column]
            switch key {
            case "COVARIANCE": columns = model.componentCovarianceColumns(names: result.variances.map(\.name))
            case "FIXCOV": columns = try model.fixedCovarianceColumns(names: result.coefficients.map(\.name))
            default: columns = try model.designColumns(random: key == "ZMATRIX", names: result.coefficients.map(\.name))
            }
            try sheet.storeMatrix(columns, id: id)
        }
        let names = Dictionary(uniqueKeysWithValues: fixed.map { ($0.id, $0.name) })
        let fixedNames = fixedTerms.map { $0.predictorIDs.compactMap { names[$0] }.joined(separator: " × ") }
        var report = result.report(in: source, response: response.name, fixed: fixedNames, shown: seen, diagnostics: diagnostics)
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return ([report], stored.last)
    }

    private static func regression(_ command: Command, sheet: inout Worksheet, defaultConstant: Bool, generalLinear: Bool,
                                   cancellation: () throws -> Void) throws -> ([AnalysisRun], String?) {
        let name = generalLinear ? "GLM" : "REGRESS"
        let syntax = AtLine(number: command.main.number, detail: "Для \(name) укажите RESPONSE и предикторы CONTINUOUS или CATEGORICAL.")
        guard command.main.tokens.count == 1 else { throw syntax }
        var response: Column?, weights: Column?
        var continuous: [Column] = [], categorical: [Column] = []
        var terms: [RegressionTerm]?
        var references: [String: Cell] = [:]
        var includeConstant = generalLinear || defaultConstant, sequentialSS = false
        var factorCoding: RegressionFactorCoding = generalLinear ? .effects : .reference
        var interval = PredictionIntervalKind.twoSided
        var confidence = 0.95
        var power: Double?
        var outputs: [(String, Token)] = []
        var mseDestination: Int?
        var nesting: [RegressionNesting] = []
        var means: [RegressionTerm] = []
        var tests: [GLMTermTest] = []
        var designDestination: Int?
        var diagnostics: Int?
        var selection = LinearRegression.Selection(method: .forward)
        var selectionMethod: LinearRegression.Selection.Method?
        var validation: LinearRegression.Validation?
        var seen = Set<String>()
        let selectionFlags = ["AICCORRECTED", "BICRITERION", "HIERARCHICAL", "NOHIERARCHICAL", "CATONLY", "ALLTERMS",
                              "ATEND", "ALWAYS", "SINGLE", "MULTIPLE", "TMSDETAILS", "FULL", "NOFULL", "GRSQUARE"]
        let selectionOptions = selectionFlags + LinearRegression.Selection.Method.allCases.map(\.rawValue)
            + ["AENTER", "AREMOVE", "ENTER", "FORCE"] + (generalLinear ? [] : ["TEST", "CVTEST"])
        let glmTables = ["NODEFAULT", "TMETHOD", "TFACTOR", "TSUMMARY", "TANOVA", "TMEANS", "TTEST",
                         "TCOEFFICIENTS", "TEQUATION", "TEXPAND", "TSIMPLE", "TDW"]
        let glmOptions = glmTables + ["NESTED", "MEANS", "TEST", "XMATRIX", "SMEANS", "BSMEANS", "TDIAGNOSTICS"]
        let options = ["RESPONSE", "CONTINUOUS", "CATEGORICAL", "TERMS", "WEIGHT", "WEIGHTS", "CONFIDENCE",
                       "ITYPE", "BINARY", "EFFECT", "REFERENCE", "CONSTANT", "NOCONSTANT", "UNSTANDARDIZED",
                       "SSQUARES", "BOXCOX", "BOX-COX", "FITS", "BFITS", "BCRESP", "RESIDUALS", "SRESIDUALS", "TRESIDUALS",
                       "HI", "COOK", "DFITS", "COEFFICIENTS", "SPVALUE", "SVIF", "SS", "SPRESS", "MSE"] + selectionOptions
            + (generalLinear ? glmOptions : [])
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(name).")
            guard clause.tokens.first?.quoted == false,
                  let option = options.first(where: { $0 == clause.verb }) ?? options.first(where: { $0.prefix(4) == clause.verb })
            else { throw error }
            let key = option == "WEIGHTS" ? "WEIGHT" : (option == "BOX-COX" ? "BOXCOX" : option)
            guard seen.insert(key).inserted || (generalLinear && key == "TEST") else { throw error }
            let args = Array(clause.tokens.dropFirst())
            func one() throws -> Token {
                guard args.count == 1, let input = args.first else { throw error }
                return input
            }
            if let method = LinearRegression.Selection.Method(rawValue: key) {
                guard args.isEmpty, selectionMethod == nil else { throw error }
                selectionMethod = method
                continue
            }
            if selectionFlags.contains(key), !args.isEmpty { throw error }
            if generalLinear, glmTables.contains(key) {
                guard args.isEmpty else { throw error }
                continue
            }
            switch key {
            case "RESPONSE": response = try column(one(), in: sheet)
            case "CONTINUOUS": continuous = try expandColumns(args).map { try column($0, in: sheet) }
            case "CATEGORICAL": categorical = try expandColumns(args).map { try column($0, in: sheet) }
            case "TERMS": terms = try modelTerms(args, sheet: sheet, error: error)
            case "NESTED": nesting = try glmNesting(args, in: sheet, error: error)
            case "MEANS":
                means = try modelTerms(args, sheet: sheet, error: error)
                guard !means.isEmpty else { throw error }
            case "TEST" where generalLinear:
                guard let slash = args.firstIndex(where: { !$0.quoted && $0.value == "/" }),
                      slash > 0, args.count > slash + 1 else { throw error }
                let tested = try modelTerms(Array(args[..<slash]), sheet: sheet, error: error)
                let denominator = Array(args.dropFirst(slash + 1))
                let useError = denominator.count == 1 && !denominator[0].quoted && denominator[0].value.uppercased() == "ERROR"
                let errorTerms = useError ? [] : try modelTerms(denominator, sheet: sheet, error: error)
                guard useError || errorTerms.count == 1 else { throw error }
                tests.append(GLMTermTest(numerators: tested, denominator: errorTerms.first))
            case "XMATRIX":
                guard let id = try matrixNumber(one(), in: sheet) else { throw error }
                designDestination = id
            case "TDIAGNOSTICS":
                guard let value = try scalarArgument(one(), sheet: sheet), value == 0 || value == 1 else { throw error }
                diagnostics = Int(value)
            case "ENTER": selection.enter = try modelTerms(args, sheet: sheet, error: error)
            case "FORCE": selection.force = try modelTerms(args, sheet: sheet, error: error)
            case "TEST", "CVTEST":
                guard validation == nil, let first = args.first, args.count <= 2 else { throw error }
                if let value = try scalarArgument(first, sheet: sheet) {
                    let seed: Int?
                    if args.count == 2 {
                        guard let base = try scalarArgument(args[1], sheet: sheet), let integer = Int(exactly: base),
                              (0...Int(Int32.max)).contains(integer) else { throw error }
                        seed = integer
                    } else {
                        seed = nil
                    }
                    if key == "TEST" {
                        guard value > 0, value < 1 else { throw error }
                        validation = .testRandom(fraction: value, seed: seed)
                    } else {
                        guard let count = Int(exactly: value), count > 1 else { throw error }
                        validation = .foldsRandom(count: count, seed: seed)
                    }
                } else {
                    let source = try column(first, in: sheet)
                    if key == "TEST" {
                        guard args.count == 2 else { throw error }
                        let token = args[1]
                        let value: Cell
                        if source.kind == .text, token.quoted { value = .text(token.value) }
                        else if let number = try scalarArgument(token, sheet: sheet), source.kind != .text { value = .number(number) }
                        else { throw error }
                        validation = .testColumn(source, testLevel: value)
                    } else {
                        guard args.count == 1 else { throw error }
                        validation = .foldsColumn(source)
                    }
                }
            case "GRSQUARE": selection.showValidationPlot = true
            case "AENTER", "AREMOVE":
                guard let value = try scalarArgument(one(), sheet: sheet), value > 0, value < 1 else { throw error }
                if key == "AENTER" { selection.alphaEnter = value } else { selection.alphaRemove = value }
            case "AICCORRECTED", "BICRITERION":
                guard !seen.isSuperset(of: ["AICCORRECTED", "BICRITERION"]) else { throw error }
                selection.useBIC = key == "BICRITERION"
            case "HIERARCHICAL", "ALWAYS": selection.hierarchy = .always
            case "ATEND": selection.hierarchy = .atEnd
            case "NOHIERARCHICAL": selection.hierarchy = .none
            case "CATONLY", "ALLTERMS": selection.categoricalOnly = key == "CATONLY"
            case "MULTIPLE", "SINGLE": selection.addTogether = key == "MULTIPLE"
            case "TMSDETAILS": break
            case "FULL", "NOFULL":
                guard seen.contains("TMSDETAILS"), !seen.isSuperset(of: ["FULL", "NOFULL"]) else { throw error }
                selection.showDetails = key == "FULL"
            case "WEIGHT": weights = try column(one(), in: sheet)
            case "CONFIDENCE":
                guard let value = try scalarArgument(one(), sheet: sheet), value > 0, value < 100 else { throw error }
                confidence = value / 100
            case "ITYPE":
                guard let value = try scalarArgument(one(), sheet: sheet),
                      let code = Int(exactly: value), let side = PredictionIntervalKind(rawValue: code) else { throw error }
                interval = side
            case "BOXCOX":
                guard let value = try scalarArgument(one(), sheet: sheet), (-5...5).contains(value) else { throw error }
                power = value
            case "BINARY", "EFFECT":
                guard args.isEmpty, !seen.isSuperset(of: ["BINARY", "EFFECT"]) else { throw error }
                factorCoding = key == "EFFECT" ? .effects : .reference
            case "CONSTANT", "NOCONSTANT":
                guard args.isEmpty, !generalLinear || key == "CONSTANT",
                      !seen.isSuperset(of: ["CONSTANT", "NOCONSTANT"]) else { throw error }
                includeConstant = key == "CONSTANT"
            case "SSQUARES", "UNSTANDARDIZED":
                guard args.isEmpty else { throw error }
                sequentialSS = key == "SSQUARES" || sequentialSS
            case "REFERENCE":
                guard !args.isEmpty, args.count.isMultiple(of: 2) else { throw error }
                for index in stride(from: 0, to: args.count, by: 2) {
                    let factor = try column(args[index], in: sheet)
                    let token = args[index + 1]
                    let value: Cell
                    if factor.kind == .dateSerial, token.quoted,
                       let date = WorksheetDates.editedSerial(token.value, display: factor.dateDisplay ?? .dateTime) { value = .number(date) }
                    else if token.quoted { value = .text(token.value) }
                    else if let number = try scalarArgument(token, sheet: sheet), number.isFinite { value = .number(number) }
                    else { throw error }
                    guard references.updateValue(value, forKey: factor.id) == nil else { throw error }
                }
            case "MSE":
                guard let id = try SessionCalculator.constantID(one()) else { throw error }
                mseDestination = id
            default: outputs.append((key, try one()))
            }
        }
        if let selectionMethod {
            selection.method = selectionMethod
            if selectionMethod == .validation {
                guard validation != nil else { throw SigmaError.invalid("Для FVALIDATION укажите TEST или CVTEST.") }
                selection.showValidationPlot = seen.contains("GRSQUARE")
            } else if validation != nil || seen.contains("GRSQUARE") {
                throw SigmaError.invalid("Для отбора по тестовым данным или блокам укажите FVALIDATION.")
            }
            if seen.contains("AENTER"), selectionMethod != .forward, selectionMethod != .stepwise { throw syntax }
            if seen.contains("AREMOVE"), selectionMethod != .backward, selectionMethod != .stepwise { throw syntax }
            if !seen.isDisjoint(with: ["AICCORRECTED", "BICRITERION"]), selectionMethod != .information { throw syntax }
        } else if !seen.isDisjoint(with: selectionOptions) {
            throw SigmaError.invalid("Для параметров отбора укажите STEPWISE, FORWARD, BACKWARD, FINFORMATION или FVALIDATION.")
        }
        let predictors = continuous + categorical
        let factorIDs = Set(categorical.map(\.id))
        let selected = Set(predictors.map(\.id))
        guard let response, response.kind != .text, !predictors.isEmpty, selected.count == predictors.count,
              continuous.allSatisfy({ $0.kind != .text }),
              Set(references.keys).isSubset(of: factorIDs), references.isEmpty || factorCoding == .reference else { throw syntax }
        if let explicit = terms, !nesting.isEmpty {
            let nestedTerms = nesting.map { RegressionTerm([$0.predictorID]) }.filter { !explicit.contains($0) }
            terms = explicit + nestedTerms
        }
        let specified = terms ?? predictors.map { RegressionTerm([$0.id]) }
        let knownTerms = Set(specified.map { $0.predictorIDs.sorted() })
        guard Set(means.map { $0.predictorIDs.sorted() }).count == means.count,
              means.allSatisfy({ knownTerms.contains($0.predictorIDs.sorted()) }),
              nesting.allSatisfy({ factorIDs.contains($0.predictorID) && Set($0.parentIDs).isSubset(of: factorIDs) }) else { throw syntax }
        let termIDs = Set(specified.flatMap(\.predictorIDs)).union(nesting.flatMap(\.parentIDs))
        guard termIDs.isSubset(of: selected), Set(references.keys).isSubset(of: termIDs) else { throw syntax }
        let active = predictors.filter { termIDs.contains($0.id) }.map { column in
            var input = column
            if !factorIDs.contains(column.id), input.kind == .dateSerial { input.kind = .numeric }
            return input
        }
        var modeledResponse = response
        modeledResponse.kind = .numeric
        if let power {
            modeledResponse.values = try response.values.map { input in
                if input == .missing { return .missing }
                guard let value = input.number, value.isFinite, value > 0 else {
                    throw SigmaError.invalid("Преобразование Бокса — Кокса требует положительного отклика.")
                }
                let transformed = power == 0 ? log(value) : pow(value, power) * (power < 0 ? -1 : 1)
                guard transformed.isFinite else { throw Statistics.rangeError }
                return .number(transformed)
            }
        }
        if power == nil, outputs.contains(where: { ["BFITS", "BCRESP", "BSMEANS"].contains($0.0) }) {
            throw SigmaError.invalid("Для обратного преобразования или сохранения преобразованного отклика укажите BOXCOX.")
        }
        if outputs.contains(where: { ["SMEANS", "BSMEANS"].contains($0.0) }), means.isEmpty {
            throw SigmaError.invalid("Укажите члены в MEANS, чтобы сохранить скорректированные средние.")
        }
        var result = try LinearRegression.fit(response: modeledResponse, predictors: active, categorical: factorIDs,
            factorCoding: factorCoding, nesting: nesting, weights: weights, confidence: confidence, explicitTerms: terms,
            includeConstant: includeConstant, interval: interval, sequentialSS: sequentialSS, referenceLevels: references,
            selection: selectionMethod == nil ? nil : selection, validation: validation, means: generalLinear ? means : nil,
            cancellation: cancellation)
        result.model.responsePower = power == 1 ? nil : power
        let source = sheet
        let destinations = try outputs.map { try destination($0.1, in: &sheet) }
        guard Set(destinations).count == destinations.count else {
            throw SigmaError.invalid("Выберите разные выходные столбцы.")
        }
        let columns = try outputs.map { kind, _ in
            let values: [Cell]
            switch kind {
            case "COEFFICIENTS": values = result.coefficients.map { .number($0.estimate) }
            case "SPVALUE": values = result.coefficients.dropFirst(includeConstant ? 1 : 0).map { $0.p.map(Cell.number) ?? .missing }
            case "SVIF": values = result.coefficients.dropFirst(includeConstant ? 1 : 0).map { $0.vif.map(Cell.number) ?? .missing }
            case "SS": values = [.number(result.s)]
            case "SPRESS": values = [result.press.map(Cell.number) ?? .missing]
            case "BCRESP": values = modeledResponse.values
            case "SMEANS", "BSMEANS":
                guard let means = result.marginalMeans else {
                    throw SigmaError.invalid("В итоговой модели нет рассчитанных средних для сохранения.")
                }
                values = try means.map { mean in
                    .number(kind == "SMEANS" ? mean.prediction.value : try result.model.originalResponse(mean.prediction.value))
                }
            default:
                var rows = Array(repeating: Cell.missing, count: sheet.rowCount)
                for row in result.observations {
                    if row.row.isMultiple(of: 256) { try cancellation() }
                    let standardized = row.standardizedResidual
                    let deleted = standardized.flatMap { value -> Double? in
                        let remaining = Double(result.errorDF) - value * value
                        guard result.errorDF > 1, remaining > 0 else { return nil }
                        return value * sqrt(Double(result.errorDF - 1) / remaining)
                    }
                    let value: Double? = switch kind {
                    case "FITS": row.fitted
                    case "BFITS": try? result.model.originalResponse(row.fitted)
                    case "RESIDUALS": row.residual
                    case "SRESIDUALS": standardized
                    case "TRESIDUALS": deleted
                    case "HI": row.leverage
                    case "COOK": row.cooksDistance
                    default: deleted.map { $0 * sqrt(row.leverage / (1 - row.leverage)) }
                    }
                    rows[row.row - 1] = value.flatMap { $0.isFinite ? .number($0) : nil } ?? .missing
                }
                values = rows
            }
            return Column(id: kind, name: kind, kind: .numeric, values: values)
        }
        if let length = columns.map({ $0.values.count }).max() {
            let padded = columns.map { column in
                var result = column
                result.storedRowCount = column.values.count
                result.values += Array(repeating: .missing, count: length - column.values.count)
                return result
            }
            try sheet.storeNumericColumns(padded, replacing: destinations)
        }
        if let mseDestination { try sheet.storeValue(.scalar(result.s * result.s), at: "K\(mseDestination)") }
        if let designDestination {
            let design = try result.designColumns(in: source, cancellation: cancellation)
            let columns = zip(result.coefficients, design).enumerated().map { index, item in
                Column(id: "C\(index + 1)", name: item.0.term, kind: .numeric, values: item.1.map(Cell.number))
            }
            try sheet.storeMatrix(columns, id: designDestination)
        }
        var report = result.report(in: source, sequentialSS: sequentialSS, generalLinear: generalLinear)
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        if generalLinear {
            report.generalLinearTablesOnly = seen.contains("NODEFAULT")
            let tables = try result.glmTables(in: source, requested: seen, diagnostics: diagnostics, tests: tests, means: means)
            report.minitabTables = tables.isEmpty ? nil : tables
        }
        return ([report], destinations.last)
    }

    private static func responseSurface(_ command: Command, sheet: inout Worksheet, screening: Bool,
                                        cancellation: () throws -> Void) throws -> ([AnalysisRun], String?) {
        let name = screening ? "SCREEN" : "RSREG"
        let syntax = AtLine(number: command.main.number, detail: "Используйте \(name) с подкомандами RESPONSE и FACTOR.")
        guard command.main.tokens.count == 1 else { throw syntax }
        let layout = ResponseSurfaceAnalysis.designColumns(for: sheet, screening: screening)
        let plackettBurman = layout?.plackettBurmanRuns != nil
        var options = ResponseSurfaceAnalysis.Options()
        options.screening = screening
        options.coded = layout?.coded ?? false
        options.plackettBurman = plackettBurman
        let byID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let inferred = screening ? (layout?.factors.compactMap { byID[$0] } ?? []) : []
        let categoryIDs = plackettBurman ? Set<String>() : sheet.responseSurfacePlan?.categorical ?? []
        let center = plackettBurman ? layout?.center.flatMap { byID[$0] } : nil
        var requestedOrder = inferred
        var response: Column?, block: Column?, weight: Column?
        var continuous = inferred.filter { $0.kind != .text && !categoryIDs.contains($0.id) }
        var categorical = inferred.filter { $0.kind == .text || categoryIDs.contains($0.id) }
        var covariates: [Column] = []
        var levelTokens: [Token]?
        var seen = Set<String>()
        var effectGraphs = Set<FactorialAnalysis.Graph>()
        var output: [(String, Token)] = []
        var selection = RegressionSelection(method: .information)
        var selectionMethod: RegressionSelection.Method?
        let optionalSelectionKeys: Set<String> = ["AICCORRECTED", "BICRITERION", "AENTER", "AREMOVE", "ENTER", "FORCE",
                                                  "HIERARCHICAL", "NOHIERARCHICAL", "CATONLY", "ALLTERMS", "ATEND",
                                                  "ALWAYS", "SINGLE", "MULTIPLE", "TMSDETAILS", "FULL", "NOFULL"]
        let methods = RegressionSelection.Method.allCases.filter { $0 != .validation }
        let selectionKeys = optionalSelectionKeys.union(methods.map(\.rawValue))
        let effectKeys = Set(FactorialAnalysis.Graph.effects.map(\.rawValue)).union(["GALLEFFECTS", "GMODEL"])
        let commandKeys = screening ? selectionKeys.union(effectKeys) : selectionKeys
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let word = clause.verb == "BLOCKS" ? "BLOCK" : clause.verb == "WEIGHTS" ? "WEIGHT" : clause.verb
            let matching = screening && word.count >= 4 ? commandKeys.filter { $0.hasPrefix(word) } : []
            let key = commandKeys.contains(word) || matching.count != 1 ? word : matching.first!
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(name).")
            guard clause.tokens.first?.quoted == false, seen.insert(key).inserted else { throw error }
            func one() throws -> Token {
                guard args.count == 1, let value = args.first else { throw error }
                return value
            }
            if screening, let method = methods.first(where: { $0.rawValue == key }) {
                guard args.isEmpty, selectionMethod == nil else { throw error }
                selectionMethod = method
                continue
            }
            if screening, optionalSelectionKeys.contains(key) {
                switch key {
                case "AENTER", "AREMOVE":
                    guard let value = try scalarArgument(one(), sheet: sheet), value > 0, value < 1 else { throw error }
                    if key == "AENTER" { selection.alphaEnter = value } else { selection.alphaRemove = value }
                case "ENTER", "FORCE":
                    let terms = try modelTerms(args, sheet: sheet, error: error)
                    if key == "ENTER" { selection.enter = terms } else { selection.force = terms }
                default:
                    guard args.isEmpty else { throw error }
                    switch key {
                    case "BICRITERION": selection.useBIC = true
                    case "NOHIERARCHICAL": selection.hierarchy = .none
                    case "ATEND": selection.hierarchy = .atEnd
                    case "CATONLY": selection.categoricalOnly = true
                    case "MULTIPLE": selection.addTogether = true
                    case "FULL": selection.showDetails = true
                    default: break
                    }
                }
                continue
            }
            if screening && effectKeys.contains(key) {
                if let graph = FactorialAnalysis.Graph(rawValue: key) {
                    guard args.isEmpty else { throw error }
                    effectGraphs.insert(graph)
                } else if key == "GMODEL" {
                    guard args.isEmpty, !seen.contains("GALLEFFECTS") else { throw error }
                } else {
                    guard !seen.contains("GMODEL"), let order = try scalarArgument(one(), sheet: sheet),
                          order == 1 || order == 2 else { throw error }
                    options.allEffectTerms = Int(order)
                }
                continue
            }
            guard !args.isEmpty else { throw error }
            switch key {
            case "RESPONSE": response = try column(one(), in: sheet)
            case "FACTOR":
                let selected = try expandColumns(args).map { try column($0, in: sheet) }
                requestedOrder = selected
                if screening {
                    continuous = selected.filter { $0.kind != .text && !categoryIDs.contains($0.id) }
                    if !seen.contains("CFACTOR") {
                        categorical = selected.filter { $0.kind == .text || categoryIDs.contains($0.id) }
                    }
                } else {
                    continuous = selected
                }
            case "CFACTOR": categorical = try expandColumns(args).map { try column($0, in: sheet) }
            case "COVARIATES" where screening: covariates = try expandColumns(args).map { try column($0, in: sheet) }
            case "BLOCK": block = try column(one(), in: sheet)
            case "WEIGHT": weight = try column(one(), in: sheet)
            case "TERMS": options.terms = try modelTerms(args, sheet: sheet, error: error)
            case "LEVELS": levelTokens = args
            case "INUNIT":
                guard let value = try scalarArgument(one(), sheet: sheet), value == 0 || value == 1 else { throw error }
                options.coded = value == 0
            case "CONFIDENCE":
                guard let value = try scalarArgument(one(), sheet: sheet), value > 0, value < 100 else { throw error }
                options.confidence = value / 100
            case "ITYPE" where screening:
                guard let value = try scalarArgument(one(), sheet: sheet), let code = Int(exactly: value),
                      let interval = PredictionIntervalKind(rawValue: code) else { throw error }
                options.interval = interval
            case "FITS", "RESIDUALS", "SRESIDUALS", "HI", "COOK":
                output.append((key, try one()))
            case "TRESIDUALS" where plackettBurman, "DFITS" where plackettBurman, "COEFFICIENTS" where plackettBurman:
                output.append((key, try one()))
            default: throw error
            }
        }
        guard let response, !continuous.isEmpty || (screening && !categorical.isEmpty),
              continuous.allSatisfy({ $0.kind != .text }) else { throw syntax }
        if let selectionMethod {
            let exclusive: [Set<String>] = [["AICCORRECTED", "BICRITERION"], ["HIERARCHICAL", "NOHIERARCHICAL"],
                                            ["CATONLY", "ALLTERMS"], ["ATEND", "ALWAYS"], ["SINGLE", "MULTIPLE"],
                                            ["FULL", "NOFULL"]]
            guard exclusive.allSatisfy({ seen.intersection($0).count <= 1 }),
                  selectionMethod == .information || seen.isDisjoint(with: exclusive[0]),
                  selection.alphaEnter == nil || selectionMethod == .forward || selectionMethod == .stepwise,
                  selection.alphaRemove == nil || selectionMethod == .backward || selectionMethod == .stepwise,
                  seen.contains("TMSDETAILS") || seen.isDisjoint(with: ["FULL", "NOFULL"]) else { throw syntax }
            selection.method = selectionMethod
            options.selection = selection
        } else if !seen.isDisjoint(with: optionalSelectionKeys) { throw syntax }
        if !effectGraphs.isEmpty { options.effectPlots = effectGraphs }
        options.categorical = Set(categorical.map(\.id))
        let selected = continuous + categorical
        let selectedIDs = Set(selected.map(\.id))
        let requestedIDs = Set(requestedOrder.map(\.id))
        let factors = screening
            ? requestedOrder.filter { selectedIDs.contains($0.id) } + selected.filter { !requestedIDs.contains($0.id) }
            : selected
        let factorLevels = plackettBurman ? factors : continuous
        let levelIDs = Set(factorLevels.map(\.id))
        options.levels = layout?.levels.filter { levelIDs.contains($0.key) } ?? [:]
        if let levelTokens {
            let error = SigmaError.invalid("В LEVELS укажите два допустимых уровня для каждого фактора.")
            let values: [Cell]
            if levelTokens.count == 1 {
                let source = try column(levelTokens[0], in: sheet)
                values = plackettBurman ? Array(source.values.prefix(source.dataRowCount))
                    : source.sampleNumbers.compactMap { $0 }.map(Cell.number)
            } else {
                values = try levelTokens.map { token in
                    if plackettBurman && token.quoted { return .text(token.value) }
                    guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                    return .number(value)
                }
            }
            guard values.count == 2 * factorLevels.count else { throw error }
            for (index, factor) in factorLevels.enumerated() {
                let pair = Array(values[(2 * index)...(2 * index + 1)])
                guard MinitabFactorialDesignFormat.valid(pair, isText: factor.kind == .text) else { throw error }
                options.levels[factor.id] = pair
            }
        }
        let fit = try ResponseSurfaceAnalysis.fit(response: response, factors: factors, covariates: covariates, block: block, center: center,
                                                  weights: weight, options: options, cancellation: cancellation)
        let report = ResponseSurfaceAnalysis.report(fit, in: sheet, screening: screening)
        let sources = Set(([response] + factors + covariates + [block, center, weight].compactMap { $0 }).map(\.id))
        let ids = try output.map { try destination($0.1, in: &sheet) }
        guard sources.isDisjoint(with: ids), Set(ids).count == ids.count else {
            throw SigmaError.invalid("Выберите разные выходные столбцы вне исходных данных.")
        }
        let coefficientCount = output.contains { $0.0 == "COEFFICIENTS" } ? fit.coefficients.count : 0
        let outputRows = max(sheet.rowCount, coefficientCount)
        let columns = zip(output, ids).map { item, id in
            if item.0 == "COEFFICIENTS" {
                let values = fit.coefficients.map { Cell.number($0.estimate) }
                    + Array(repeating: Cell.missing, count: outputRows - coefficientCount)
                return Column(id: id, name: id, kind: .numeric, values: values, storedRowCount: coefficientCount)
            }
            var values = Array(repeating: Cell.missing, count: outputRows)
            for row in fit.observations {
                let value: Double?
                switch item.0 {
                case "FITS": value = row.fitted
                case "RESIDUALS": value = row.residual
                case "SRESIDUALS": value = row.standardizedResidual
                case "HI": value = row.leverage
                case "TRESIDUALS", "DFITS":
                    if let standardized = row.standardizedResidual, fit.errorDF > 1, row.leverage < 1,
                       Double(fit.errorDF) > standardized * standardized {
                        let deleted = standardized * sqrt(Double(fit.errorDF - 1) / (Double(fit.errorDF) - standardized * standardized))
                        value = item.0 == "DFITS" ? deleted * sqrt(row.leverage / (1 - row.leverage)) : deleted
                    } else { value = nil }
                default: value = row.cooksDistance
                }
                values[row.row - 1] = value.map(Cell.number) ?? .missing
            }
            return Column(id: id, name: id, kind: .numeric, values: values)
        }
        if !ids.isEmpty { try sheet.storeAnalysisColumns(columns, replacing: ids) }
        return ([report], ids.last)
    }

    private static func preprocessVariability(_ command: Command, sheet: inout Worksheet,
                                              cancellation: () throws -> Void) throws -> String? {
        let error = AtLine(number: command.main.number, detail: "Укажите VPREPROCESS с REPEATS, REPLICATES или DEFINE.")
        let clauses = command.subcommands.filter { !$0.tokens.isEmpty }
        guard command.main.tokens.count == 1, let first = clauses.first,
              first.tokens.first?.quoted == false, ["REPEATS", "REPLICATES", "DEFINE"].contains(first.verb) else { throw error }
        let mode = first.verb
        let keys: Set<String> = mode == "DEFINE" ? ["COUNT"]
            : mode == "REPEATS" ? ["RESPONSE", "STDEV", "COUNT", "RMEAN"] : ["RESPONSE", "STDEV", "COUNT", "COVARIATES"]
        var options: [String: [Token]] = [:]
        for clause in clauses.dropFirst() {
            guard clause.tokens.first?.quoted == false, keys.contains(clause.verb),
                  clause.tokens.count > 1, options[clause.verb] == nil else {
                throw AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(mode).")
            }
            options[clause.verb] = try expandColumns(Array(clause.tokens.dropFirst()))
        }
        let design = try VariabilityPreprocessing.design(in: sheet)
        let responseTokens = mode == "DEFINE" ? try expandColumns(Array(first.tokens.dropFirst())) : options["RESPONSE"] ?? []
        let responses = try responseTokens.map { try column($0, in: sheet) }
        let repeats = mode == "REPEATS"
        guard mode == "DEFINE" || first.tokens.count == 1,
              ((repeats ? 2 : 1)...2_048).contains(responses.count),
              responses.allSatisfy({ $0.kind == .numeric }), Set(responses.map(\.id)).count == responses.count,
              let countTokens = options["COUNT"], countTokens.count == (repeats ? 1 : responses.count) else { throw error }
        if mode == "DEFINE" {
            for (deviation, token) in zip(responses, countTokens) {
                try cancellation()
                let binding: VariabilityPreprocessing.Counts
                let values: [Cell]
                if let count = try find(token, in: sheet) {
                    guard count.kind == .numeric, count.id != deviation.id else { throw error }
                    binding = .column(count.id)
                    values = count.values
                } else {
                    guard let value = try scalarArgument(token, sheet: sheet), let count = Int(exactly: value), count >= 0 else {
                        throw error
                    }
                    binding = .constant(count)
                    values = Array(repeating: .number(value), count: sheet.rowCount)
                }
                for (index, pair) in zip(deviation.values, values).enumerated() {
                    if index.isMultiple(of: 256) { try cancellation() }
                    let (sd, count) = pair
                    if count == .missing && sd == .missing { continue }
                    guard let number = count.number, let integer = Int(exactly: number), integer >= 0,
                          sd == .missing || (integer >= 2 && sd.number.map({ $0.isFinite && $0 >= 0 }) == true) else {
                        throw SigmaError.invalid("Проверьте стандартное отклонение и целое число повторов в строке \(index + 1).")
                    }
                }
                if sheet.variabilityInputs == nil { sheet.variabilityInputs = [:] }
                let previous = sheet.variabilityInputs?[deviation.id]
                if previous?.counts != binding {
                    sheet.variabilityInputs?[deviation.id] = .init(counts: binding, location: nil, archiveType: nil)
                }
            }
            return nil
        }
        guard let deviations = options["STDEV"], deviations.count == countTokens.count,
              (options["RMEAN"]?.count ?? 0) <= 1 else { throw error }
        let covariates = try (options["COVARIATES"] ?? []).map { try column($0, in: sheet) }
        let layoutRoles = [sheet.factorialLayout?.standardOrder, sheet.factorialLayout?.runOrder].compactMap { $0 }
        let reserved = Set((design + responses).map(\.id) + layoutRoles)
        guard covariates.count <= 50, covariates.allSatisfy({ $0.kind == .numeric }),
              Set(covariates.map(\.id)).count == covariates.count, reserved.isDisjoint(with: covariates.map(\.id))
        else { throw error }
        let values = repeats ? [try VariabilityPreprocessing.repeated(responses, rowCount: sheet.rowCount, cancellation: cancellation)]
            : try VariabilityPreprocessing.replicated(responses, by: design, covariates: covariates,
                                                     rowCount: sheet.rowCount, cancellation: cancellation)
        let targets = try (deviations + countTokens + (options["RMEAN"] ?? [])).map {
            try destination($0, in: &sheet, allowBareName: true)
        }
        guard Set(targets).count == targets.count,
              reserved.union(covariates.map(\.id)).isDisjoint(with: targets) else {
            throw SigmaError.invalid("Выберите отдельные выходные столбцы вне исходных данных и факторного плана.")
        }
        var written: [Column] = []
        for (index, value) in values.enumerated() {
            let sd = targets[index], count = targets[values.count + index]
            let mean = repeats && targets.count == 3 ? targets[2] : nil
            written.append(Column(id: sd, name: sd, kind: .numeric, values: value.deviations, storedRowCount: value.usedRows))
            written.append(Column(id: count, name: count, kind: .numeric, values: value.counts, storedRowCount: value.usedRows))
            if let mean { written.append(Column(id: mean, name: mean, kind: .numeric, values: value.means, storedRowCount: value.usedRows)) }
            if sheet.variabilityInputs == nil { sheet.variabilityInputs = [:] }
            sheet.variabilityInputs?[sd] = .init(counts: .column(count), location: mean, archiveType: repeats ? 0 : nil,
                                                 replicated: repeats ? nil : true)
        }
        try sheet.storeAnalysisColumns(written, replacing: written.map(\.id))
        return written.last?.id
    }

    private static func factorialAnalysis(_ command: Command, binary: Bool, general: Bool, screening: Bool,
                                          variability: Bool, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> ([AnalysisRun], String?) {
        let name = variability ? "VFACTORIAL" : screening ? "BSCREEN" : binary
            ? (general ? "BGFACTORIAL" : "BFFACTORIAL") : (general ? "GFACTORIAL" : "FFACTORIAL")
        let syntax = AtLine(number: command.main.number, detail: "Укажите \(name) с подкомандами RESPONSE и FACTOR.")
        guard command.main.tokens.count == 1 else { throw syntax }
        let binaryOutputs = Dictionary(uniqueKeysWithValues: BinaryFactorialAnalysis.Output.allCases.map { ($0.rawValue, $0.title) })
        let variabilityOutputs: [String: FactorialAnalysis.Output] = [
            "LFITS": .fits, "BFITS": .fittedDeviation, "LRESIDUALS": .residuals, "RRESIDUALS": .ratioResidual,
            "SLRESIDUALS": .standardized, "LNRESP": .logResponse, "REFFECTS": .ratioEffect, "EFFECTS": .effects,
            "HI": .leverage, "COOK": .cook, "DFITS": .differenceFits, "COEFFICIENTS": .coefficients, "SMEANS": .means
        ]
        let linearOutputs = Dictionary(uniqueKeysWithValues: FactorialAnalysis.Output.allCases
            .filter { !$0.isVariabilityOnly }.map { ($0.rawValue, $0.title) })
        var storage = variability ? variabilityOutputs.mapValues(\.title) : binary ? binaryOutputs : linearOutputs
        if general { storage.removeValue(forKey: FactorialAnalysis.Output.effects.rawValue) }
        if variability {
            storage["SWEIGHTS"] = "Веса по оценённому разбросу"
            storage["SADJUSTED"] = "Скорректированные веса для среднего отклика"
        }
        let links = Dictionary(uniqueKeysWithValues: BinaryLogistic.Link.allCases.map { ($0.rawValue.uppercased(), $0) })
        var keys: Set<String> = ["RESPONSE", "FACTOR", "COVARIATES", "BLOCKS", "TERMS", "LEVELS", "MEANS", "TMEANS",
                                 "CONFIDENCE", "ITYPE", "TOLERANCE", "GFOURPACK", "RTYPE", "GMODEL", "XMATRIX"]
        keys.formUnion(FactorialAnalysis.Graph.allCases.map(\.rawValue))
        keys.formUnion(storage.keys)
        keys.formUnion(general ? ["NLEVELS"] : ["CTPT", "INUNIT"])
        if binary {
            keys.formUnion(["EVNAME", "WEIGHT", "SEQDEVIANCE", "PEARSON", "HGROUP", "ITERATION", "CTOLERANCE",
                            "START", "XPWXINVERSE", "THOSMER"])
            keys.formUnion(links.keys)
            if general || screening { keys.formUnion(["TODDS", "INCREMENT"]) }
            if screening {
                keys.formUnion(["AICCORRECTED", "BICRITERION", "AENTER", "AREMOVE", "ENTER", "FORCE", "HIERARCHICAL",
                                "ALLTERMS", "CATEGORICAL", "ALWAYS", "ATEND", "SINGLE", "MULTIPLE", "NOHIERARCHICAL", "GALLEFFECTS"])
                keys.formUnion(RegressionSelection.Method.allCases.filter { $0 != .validation }.map(\.rawValue))
                keys.remove("CTPT")
            }
        } else if variability {
            keys.formUnion(["COUNT", "MLE", "NODEFAULT", "TSIMPLE", "TMETHOD", "TANOVA", "TSUMMARY",
                            "TCOEFFICIENT", "NOFULL", "TEQUATION", "TDIAGNOSTICS", "TALIAS", "RMEANS", "ACOVARIATES"])
        } else {
            keys.formUnion(general ? ["WEIGHTS", "WEIGHT", "TOLER"] : ["WEIGHTS"])
        }
        var options = FactorialAnalysis.Options()
        options.generalFull = general
        var binaryOptions = BinaryFactorialAnalysis.Options()
        let screeningLayout = screening ? ResponseSurfaceAnalysis.designColumns(for: sheet, screening: true) : nil
        if screening {
            binaryOptions.plackettBurman = screeningLayout?.plackettBurmanRuns != nil
            options.screeningCategories = binaryOptions.plackettBurman ? [] : sheet.responseSurfacePlan?.categorical ?? []
            options.coded = screeningLayout?.coded ?? false
            if binaryOptions.plackettBurman { options.curvature = false }
        }
        var selection = RegressionSelection(method: .information)
        var selectionMethod: RegressionSelection.Method?
        let selectionKeys: Set<String> = ["AICCORRECTED", "BICRITERION", "AENTER", "AREMOVE", "ENTER", "FORCE",
                                          "HIERARCHICAL", "NOHIERARCHICAL", "ALLTERMS", "CATEGORICAL", "ALWAYS",
                                          "ATEND", "SINGLE", "MULTIPLE"]
        var responses: [Column] = []
        var trials: Column?, block: Column?, center: Column?, weight: Column?, order: Column?
        var counts: Column?, fixedCount: Double?, location: Column?
        var adjustedCovariates: [Column] = []
        var variabilityMethod = FactorialAnalysis.VariabilityMethod.leastSquares
        var factors: [Column] = [], covariates: [Column] = [], levels: [Cell]?
        var levelCounts: [Int]?
        var seen: Set<String> = [], graphs: Set<FactorialAnalysis.Graph> = []
        var output: [(String, [Token])] = []
        var matrixID: Int?, covarianceID: Int?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let verb = variability && clause.verb == "FACTORS" ? "FACTOR" : clause.verb
            let choices = keys.filter { verb.count >= 4 && $0.hasPrefix(verb) }
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(verb) для \(name).")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.contains(verb) ? verb : choices.count == 1 ? choices.first : nil,
                  seen.insert(key).inserted else { throw error }
            func one() throws -> Token {
                guard args.count == 1 else { throw error }
                return args[0]
            }
            func scalar() throws -> Double {
                guard let number = try scalarArgument(one(), sheet: sheet) else { throw error }
                return number
            }
            func integer() throws -> Int {
                guard let number = Int(exactly: try scalar()) else { throw error }
                return number
            }
            if let graph = FactorialAnalysis.Graph(rawValue: key) {
                guard !general || graph == .pareto || FactorialAnalysis.Graph.residuals.contains(graph) else { throw error }
                graphs.insert(graph)
                if graph == .orderResidual, args.count == 1 { order = try column(args[0], in: sheet) }
                else if !args.isEmpty { throw error }
            } else if storage[key] != nil {
                output.append((key, general ? try expandColumns(args) : [try one()]))
            } else if binary, let link = links[key] {
                guard args.isEmpty, seen.intersection(links.keys).count == 1 else { throw error }
                binaryOptions.link = link
            } else if screening, let method = RegressionSelection.Method(rawValue: key) {
                guard args.isEmpty, selectionMethod == nil else { throw error }
                selectionMethod = method
            } else {
                switch key {
                case "RESPONSE":
                    let fields = try expandColumns(args)
                    guard binary ? fields.count == 2 : general ? (1...25).contains(fields.count) : fields.count == 1 else { throw error }
                    responses = try fields.prefix(binary ? 1 : fields.count).map { try column($0, in: sheet) }
                    if binary { trials = try column(fields[1], in: sheet) }
                case "COUNT":
                    let token = try one()
                    counts = try find(token, in: sheet)
                    if counts == nil {
                        guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                        fixedCount = value
                    }
                case "MLE":
                    guard args.isEmpty else { throw error }
                    variabilityMethod = .maximumLikelihood
                case "NODEFAULT", "TSIMPLE", "TMETHOD", "TANOVA", "TSUMMARY", "TCOEFFICIENT", "NOFULL", "TEQUATION", "TALIAS":
                    guard args.isEmpty else { throw error }
                case "TDIAGNOSTICS":
                    guard args.isEmpty || (try? integer()) == 0 else { throw error }
                case "RMEANS": location = try column(one(), in: sheet)
                case "ACOVARIATES":
                    guard !args.isEmpty else { throw error }
                    adjustedCovariates = try expandColumns(args).map { try column($0, in: sheet) }
                case "FACTOR": factors = try expandColumns(args).map { try column($0, in: sheet) }
                case "COVARIATES": covariates = try expandColumns(args).map { try column($0, in: sheet) }
                case "BLOCKS": block = try column(one(), in: sheet)
                case "CTPT": center = try column(one(), in: sheet)
                case "WEIGHTS", "WEIGHT": weight = try column(one(), in: sheet)
                case "TERMS":
                    options.terms = try modelTerms(args, sheet: sheet, error: error)
                case "MEANS":
                    options.meanTerms = try modelTerms(args, sheet: sheet, error: error)
                case "TMEANS":
                    guard args.isEmpty else { throw error }
                case "INUNIT":
                    let unit = try integer()
                    guard unit == 0 || unit == 1 else { throw error }
                    options.coded = unit == 0
                case "LEVELS":
                    if args.count == 1, let source = try find(args[0], in: sheet) {
                        levels = Array(source.values.prefix(source.dataRowCount))
                    } else {
                        levels = try args.map { value in
                            if value.quoted { return .text(value.value) }
                            guard let number = try scalarArgument(value, sheet: sheet) else { throw error }
                            return .number(number)
                        }
                    }
                case "NLEVELS":
                    levelCounts = try args.map { token in
                        guard let number = try scalarArgument(token, sheet: sheet), let count = Int(exactly: number),
                              (2...100).contains(count) else { throw error }
                        return count
                    }
                case "CONFIDENCE": options.confidence = try scalar() / 100
                case "ITYPE": options.intervalType = try integer()
                case "TOLERANCE", "TOLER": options.tolerance = try scalar()
                case "GFOURPACK":
                    guard args.count <= 1 else { throw error }
                    graphs.formUnion(FactorialAnalysis.Graph.residuals)
                    if let argument = args.first { order = try column(argument, in: sheet) }
                case "RTYPE":
                    guard let type = FactorialAnalysis.Residual(rawValue: try integer()) else { throw error }
                    options.residual = type
                case "GMODEL":
                    guard args.isEmpty, !seen.contains("GALLEFFECTS") else { throw error }
                case "GALLEFFECTS":
                    let order = try integer()
                    guard (1...2).contains(order), !seen.contains("GMODEL") else { throw error }
                    binaryOptions.allEffectTerms = order
                case "THOSMER", "TODDS":
                    guard args.isEmpty else { throw error }
                case "INCREMENT":
                    binaryOptions.oddsIncrements = try args.map { token in
                        guard let value = try scalarArgument(token, sheet: sheet), value.isFinite, value != 0 else { throw error }
                        return value
                    }
                case "XMATRIX":
                    guard let id = try matrixNumber(one(), in: sheet) else { throw error }
                    matrixID = id
                case "XPWXINVERSE":
                    guard let id = try matrixNumber(one(), in: sheet) else { throw error }
                    covarianceID = id
                case "EVNAME":
                    let event = try one()
                    guard event.quoted else { throw error }
                    binaryOptions.eventName = event.value
                case "SEQDEVIANCE", "PEARSON":
                    guard args.isEmpty else { throw error }
                    if key == "SEQDEVIANCE" { binaryOptions.sequential = true }
                    else { binaryOptions.pearson = true }
                case "HGROUP": binaryOptions.hosmerGroups = try integer()
                case "ITERATION": binaryOptions.iterations = try integer()
                case "CTOLERANCE": binaryOptions.convergence = try scalar()
                case "START":
                    let source = try column(one(), in: sheet)
                    let values = source.sampleNumbers
                    guard source.kind == .numeric, !values.isEmpty, values.allSatisfy({ $0 != nil }) else { throw error }
                    binaryOptions.start = values.compactMap { $0 }
                case "AENTER": selection.alphaEnter = try scalar()
                case "AREMOVE": selection.alphaRemove = try scalar()
                case "ENTER": selection.enter = try modelTerms(args, sheet: sheet, error: error)
                case "FORCE": selection.force = try modelTerms(args, sheet: sheet, error: error)
                case "AICCORRECTED", "BICRITERION", "HIERARCHICAL", "NOHIERARCHICAL",
                     "ALLTERMS", "CATEGORICAL", "ALWAYS", "ATEND", "SINGLE", "MULTIPLE":
                    guard args.isEmpty else { throw error }
                    switch key {
                    case "BICRITERION": selection.useBIC = true
                    case "NOHIERARCHICAL": selection.hierarchy = .none
                    case "ATEND": selection.hierarchy = .atEnd
                    case "CATEGORICAL": selection.categoricalOnly = true
                    case "MULTIPLE": selection.addTogether = true
                    default: break
                    }
                default: throw error
                }
            }
        }
        if screening {
            if factors.isEmpty, let screeningLayout {
                factors = screeningLayout.factors.compactMap { id in sheet.columns.first { $0.id == id } }
            }
            if binaryOptions.plackettBurman, let point = screeningLayout?.center {
                center = sheet.columns.first { $0.id == point && $0.values.contains(.number(0)) }
            }
            let ids = Set(factors.map(\.id))
            options.screeningCategories = options.screeningCategories?.intersection(ids)
            options.levels = screeningLayout?.levels.filter { ids.contains($0.key) } ?? [:]
            if let selectionMethod {
                selection.method = selectionMethod
                binaryOptions.selection = selection
            } else if !seen.isDisjoint(with: selectionKeys) { throw syntax }
        }
        guard !responses.isEmpty, !factors.isEmpty, Set(responses.map(\.id)).count == responses.count,
              output.allSatisfy({ $0.1.count == responses.count }) else { throw syntax }
        if (seen.contains("SMEANS") || seen.contains("TMEANS")) && options.meanTerms.isEmpty {
            throw SigmaError.invalid("Укажите члены модели в MEANS перед использованием TMEANS или SMEANS.")
        }
        if general && ((levels == nil) != (levelCounts == nil)) { throw syntax }
        if let levels {
            let counts = levelCounts ?? Array(repeating: 2, count: factors.count)
            guard counts.count == factors.count, levels.count == counts.reduce(0, +),
                  Set(factors.map(\.id)).count == factors.count else { throw syntax }
            var offset = 0
            for (factor, count) in zip(factors, counts) {
                options.levels[factor.id] = Array(levels[offset..<(offset + count)])
                offset += count
            }
            if general { options.coded = true }
        }
        if variability, !seen.contains("COUNT"), let response = responses.first,
           let binding = sheet.variabilityInputs?[response.id] {
            switch binding.counts {
            case .column(let id): counts = sheet.columns.first { $0.id == id }
            case .constant(let count): fixedCount = Double(count)
            }
        }
        guard seen.contains("SADJUSTED") || (location == nil && adjustedCovariates.isEmpty) else { throw syntax }
        if seen.contains("SADJUSTED"), location == nil,
           let id = responses.first.flatMap({ sheet.variabilityInputs?[$0.id]?.location }) {
            location = sheet.columns.first { $0.id == id }
        }
        if !graphs.isEmpty || (variability && seen.contains("NODEFAULT")) { options.graphs = graphs }
        if variabilityMethod == .maximumLikelihood, !seen.isDisjoint(with: ["COOK", "DFITS"]) {
            throw SigmaError.invalid("Для MLE доступны логарифмические и относительные остатки, а также рычаги.")
        }
        var matrix: [Column] = [], covariance: [Column] = []
        var reports: [AnalysisRun] = [], requested: [(String, Token, [Cell])] = []
        for (index, response) in responses.enumerated() {
            if let trials {
                binaryOptions.model = options
                let outcome = try BinaryFactorialAnalysis.fit(response: response, trials: trials, factors: factors, covariates: covariates,
                                                              block: block, center: center, weight: weight, order: order,
                                                              options: binaryOptions, cancellation: cancellation)
                reports.append(outcome.result.report(in: sheet))
                matrix = outcome.matrix
                covariance = covarianceID == nil ? [] : try outcome.covarianceColumns()
                requested += output.map { ($0.0, $0.1[index], outcome.result.values(for: BinaryFactorialAnalysis.Output(rawValue: $0.0)!)) }
            } else {
                let outcome: FactorialAnalysis.Outcome
                if variability {
                    outcome = try FactorialAnalysis.fitVariability(response: response, counts: counts, count: fixedCount,
                                                                   factors: factors, covariates: covariates, block: block,
                                                                   center: center, order: order, method: variabilityMethod,
                                                                   options: options, cancellation: cancellation)
                } else {
                    outcome = try FactorialAnalysis.fit(response: response, factors: factors, covariates: covariates,
                                                        block: block, center: center, weight: weight, order: order, options: options,
                                                        cancellation: cancellation)
                }
                var report = outcome.result.report(in: sheet)
                report.minitabCommandLines = command.text.components(separatedBy: .newlines)
                report.minitabSourceColumns = ([response] + factors + covariates + adjustedCovariates
                    + [block, center, weight, order, counts, location].compactMap { $0 }).map(\.id)
                reports.append(report)
                matrix = outcome.matrix
                requested += try output.map { key, tokens in
                    let values: [Cell]
                    switch key {
                    case "SWEIGHTS":
                        values = try outcome.result.fittedVarianceWeights(in: sheet, cancellation: cancellation)
                    case "SADJUSTED":
                        let grouping = sheet.factorialLayout == nil ? factors + [block, center].compactMap { $0 } : nil
                        values = try outcome.result.adjustedVarianceWeights(in: sheet, rowMeans: location,
                            covariates: adjustedCovariates, grouping: grouping, cancellation: cancellation)
                    default:
                        let field = variabilityOutputs[key] ?? FactorialAnalysis.Output(rawValue: key)!
                        values = outcome.result.values(for: field)
                    }
                    return (key, tokens[index], values)
                }
            }
        }
        var destinations: [String] = []
        if !requested.isEmpty {
            destinations = try requested.map { try destination($0.1, in: &sheet) }
            var sourceIDs = Set((responses + factors + covariates + adjustedCovariates
                + [trials, block, center, weight, order, counts, location].compactMap { $0 }).map(\.id))
            if seen.contains("SWEIGHTS") || seen.contains("SADJUSTED"), let layout = sheet.factorialLayout {
                sourceIDs.formUnion(layout.factors + [layout.block, layout.center, layout.standardOrder, layout.runOrder].compactMap { $0 })
            }
            guard Set(destinations).count == destinations.count, sourceIDs.isDisjoint(with: destinations) else {
                throw SigmaError.invalid("Выберите отдельные выходные столбцы для факторного анализа.")
            }
            let rows = requested.map { $0.2.count }.max() ?? 0
            let values = requested.map { key, _, cells in
                Column(id: key, name: storage[key]!, kind: .numeric,
                       values: cells + Array(repeating: .missing, count: rows - cells.count), storedRowCount: cells.count)
            }
            try sheet.storeAnalysisColumns(values, replacing: destinations)
        }
        if let matrixID { try sheet.storeMatrix(matrix, id: matrixID) }
        if let covarianceID {
            guard covarianceID != matrixID else { throw syntax }
            try sheet.storeMatrix(covariance, id: covarianceID)
        }
        return (reports, destinations.last)
    }

    private static func factorialPlots(_ command: Command, sheet: Worksheet, models: [AnalysisRun],
                                       cancellation: () throws -> Void) throws -> AnalysisRun {
        guard command.main.tokens.count == 2 else { throw SigmaError.invalid("Укажите столбец отклика для FACPLOT.") }
        let response = try column(command.main.tokens[1], in: sheet)
        let source = models.reversed().first { run in
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision else { return false }
            guard let model = run.factorialPredictionModel ?? run.factorialAnalysis?.fit.model else { return false }
            return model.responseColumnID.map { $0 == response.id }
                ?? (model.response.caseInsensitiveCompare(response.name) == .orderedSame)
        }
        guard let source, let model = source.factorialPredictionModel else {
            throw SigmaError.invalid("Подгоните факторную модель для выбранного отклика на текущем листе.")
        }
        let keys = ["FACTORS", "GMAIN", "GINT", "LOWER", "GMODEL"]
        var seen = Set<String>(), factors: [Column] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = clause.tokens.dropFirst()
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для FACPLOT.")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.first(where: { $0 == clause.verb || (clause.verb.count == 4 && $0.hasPrefix(clause.verb)) }),
                  seen.insert(key).inserted else { throw error }
            switch key {
            case "FACTORS":
                guard !args.isEmpty else { throw error }
                factors = try expandColumns(Array(args)).map { try column($0, in: sheet) }
            default:
                guard args.isEmpty else { throw error }
            }
        }
        if factors.isEmpty {
            let ids = sheet.factorialLayout?.factors ?? model.predictors
                .filter { $0.isCategorical || model.surfaceCoding?[$0.id] != nil }.map(\.id)
            factors = ids.compactMap { id in sheet.columns.first { $0.id == id } }
        }
        guard !seen.contains("GINT") || factors.count >= 2 else {
            throw SigmaError.invalid("Для графика взаимодействия нужны минимум два фактора.")
        }
        let defaults = seen.isDisjoint(with: ["GMAIN", "GINT"])
        let tables = try FactorialEffectsPlot.tables(response: response, factors: factors, sheet: sheet, model: model,
                                                     fit: source.factorialAnalysis?.fit, main: defaults || seen.contains("GMAIN"),
                                                     interactions: (defaults && factors.count >= 2) || seen.contains("GINT"),
                                                     cancellation: cancellation)
        var report = AnalysisRun(title: FactorialEffectsPlot.title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: ([response] + factors).map(\.name), metrics: [])
        report.minitabTables = tables
        report.minitabSourceColumns = ([response] + factors).map(\.id)
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return report
    }

    private static func generalFactorialDesign(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> (GeneralFactorialDesign.Plan, Bool, Int) {
        let invalid = SigmaError.invalid("Укажите для FDESIGN от 2 до 15 факторов с числом уровней от 2 до 100.")
        func integer(_ token: Token) throws -> Int? {
            try scalarArgument(token, sheet: sheet).flatMap { Int(exactly: $0) }
        }
        let counts = try command.main.tokens.dropFirst().map { token in
            guard let value = try integer(token), (2...100).contains(value) else { throw invalid }
            return value
        }
        guard (2...15).contains(counts.count) else { throw invalid }
        let keys = ["REPS", "REPLICATES", "REPLICATE", "RBLOCK", "BLOCK", "LEVELS", "RANDOMIZE", "RANDOM",
                    "DESIGN", "NAMES", "BRIEF"]
        var replicates = 1, brief = 2
        var blocked = false, randomize = false, save = false
        var names: [String]?, levels: [Cell]?, seed: Int?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let tokens = Array(clause.tokens.dropFirst()), word = clause.verb
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(word) для FDESIGN.")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.first(where: { $0 == word || (word.count == 4 && $0.hasPrefix(word)) }) else { throw error }
            switch key {
            case "REPS", "REPLICATES", "REPLICATE":
                guard tokens.count == 1, let count = try integer(tokens[0]), (1...50).contains(count) else { throw error }
                replicates = count
            case "BRIEF":
                guard tokens.count == 1, let count = try integer(tokens[0]), (0...3).contains(count) else { throw error }
                brief = count
            case "RBLOCK", "BLOCK":
                guard tokens.isEmpty || (key == "BLOCK" && tokens.count == 1 && (tokens[0].quoted || columnNumber(tokens[0].value) != nil)) else { throw error }
                blocked = true
            case "RANDOMIZE", "RANDOM":
                guard tokens.count <= 1 else { throw error }
                seed = nil
                if let token = tokens.first {
                    guard let value = try integer(token) else { throw error }
                    seed = value
                }
                randomize = true
            case "DESIGN":
                guard tokens.isEmpty else { throw error }
                save = true
            case "NAMES":
                guard save, tokens.count == counts.count, tokens.allSatisfy(\.quoted) else { throw error }
                names = tokens.map(\.value)
            case "LEVELS":
                if tokens.count == 1, let source = try find(tokens[0], in: sheet), source.kind == .numeric {
                    levels = Array(source.values.prefix(source.dataRowCount))
                } else {
                    levels = try tokens.map { token in
                        if token.quoted { return .text(token.value) }
                        guard let number = try scalarArgument(token, sheet: sheet) else { throw error }
                        return .number(number)
                    }
                }
                guard levels?.count == counts.reduce(0, +) else { throw error }
            default: throw error
            }
        }
        let factorNames = names ?? Array(TwoLevelFactorial.letters.prefix(counts.count))
        var offset = 0
        let factors = counts.enumerated().map { index, count in
            let observed = levels.map { Array($0[offset..<(offset + count)]) } ?? (1...count).map { .number(Double($0)) }
            offset += count
            return GeneralFactorialDesign.Factor(factorNames[index], levels: observed)
        }
        var options = GeneralFactorialDesign.Options(factors: factors)
        options.replicates = replicates
        options.blockOnReplicates = blocked
        options.randomize = randomize
        options.seed = seed
        return (try GeneralFactorialDesign.make(options, cancellation: cancellation), save, brief)
    }

    private static func twoLevelFactorial(_ command: Command, sheet: Worksheet, plackettBurman: Bool,
                                          cancellation: () throws -> Void)
        throws -> (TwoLevelFactorial.Plan, Bool, Int) {
        let args = Array(command.main.tokens.dropFirst())
        func integer(_ argument: Token) throws -> Int? {
            try scalarArgument(argument, sheet: sheet).flatMap { Int(exactly: $0) }
        }
        let verb = plackettBurman ? "PBDESIGN" : "FFDESIGN"
        let maxFactors = plackettBurman ? 47 : 15
        guard (1...2).contains(args.count), let count = try integer(args[0]), (2...maxFactors).contains(count) else {
            throw SigmaError.invalid("Укажите для \(verb) число факторов от 2 до \(maxFactors) и число опытов из каталога.")
        }
        let runs = try args.count == 2 ? integer(args[1]) : nil
        guard args.count == 1 || runs != nil else { throw SigmaError.invalid("Укажите целое число опытов.") }
        let common = ["REPS", "LEVELS", "RANDOMIZE", "DESIGN", "NAMES", "BRIEF"]
        let keys = common + (plackettBurman ? ["CENTER", "RBLOCK"] : ["BLOCKS", "CPBLOCK", "FOLD", "FRACTION", "ALIAS", "ADD"])
        var options = TwoLevelFactorial.Options(factors: [], runs: runs)
        var names: [String]?, levels: [Cell]?
        options.plackettBurman = plackettBurman
        var save = false, brief = 2, blockReplicates = false
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let tokens = Array(clause.tokens.dropFirst()), word = clause.verb
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(word) для \(verb).")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.first(where: { $0 == word || (word.count == 4 && $0.hasPrefix(word)) }) else { throw error }
            func whole() throws -> Int {
                guard tokens.count == 1, let value = try integer(tokens[0]) else { throw error }
                return value
            }
            switch key {
            case "REPS": options.replicates = try whole()
            case "CPBLOCK", "CENTER":
                options.centerPoints = try whole()
                if plackettBurman, !(0...50).contains(options.centerPoints) { throw error }
            case "RBLOCK":
                guard tokens.isEmpty else { throw error }
                blockReplicates = true
            case "FRACTION": options.fraction = try whole()
            case "ALIAS": options.aliasOrder = try whole()
            case "BRIEF":
                brief = try whole()
                guard (0...(plackettBurman ? 3 : 4)).contains(brief) else { throw error }
            case "BLOCKS":
                guard !tokens.isEmpty, tokens.allSatisfy({ !$0.quoted }) else { throw error }
                if tokens.count == 1, let number = try integer(tokens[0]) {
                    options.blockCount = number
                    options.blockGenerators = []
                } else {
                    options.blockCount = 1
                    options.blockGenerators = tokens.map { $0.value.uppercased() }
                }
            case "FOLD":
                guard tokens.allSatisfy({ !$0.quoted }) else { throw error }
                options.fold = tokens.map { $0.value.uppercased() }
            case "RANDOMIZE":
                guard tokens.count <= 1 else { throw error }
                options.randomize = true
                options.seed = nil
                if let token = tokens.first {
                    if plackettBurman {
                        guard let seed = try integer(token) else { throw error }
                        options.seed = seed == 0 ? nil : UInt64(seed.magnitude)
                    } else {
                        guard let value = try scalarArgument(token, sheet: sheet), let seed = UInt64(exactly: value),
                              seed > 0 else { throw error }
                        options.seed = seed
                    }
                }
            case "DESIGN":
                guard tokens.isEmpty else { throw error }
                save = true
            case "NAMES":
                guard save, !tokens.isEmpty, tokens.allSatisfy(\.quoted) else { throw error }
                names = tokens.map(\.value)
            case "LEVELS":
                if tokens.count == 1, let source = try find(tokens[0], in: sheet), source.kind == .numeric {
                    levels = Array(source.values.prefix(source.dataRowCount))
                } else {
                    levels = try tokens.map { token in
                        if token.quoted { return .text(token.value) }
                        guard let number = try scalarArgument(token, sheet: sheet) else { throw error }
                        return .number(number)
                    }
                }
            case "ADD":
                guard !tokens.isEmpty, tokens.allSatisfy({ !$0.quoted }) else { throw error }
                do { options.extraGenerators = try TwoLevelFactorial.additionalGenerators(tokens.map(\.value).joined(separator: " "), baseFactors: count) }
                catch { throw AtLine(number: clause.number, detail: error.localizedDescription) }
            default: throw error
            }
        }
        if blockReplicates { options.blockCount = options.replicates }
        let n = count + options.extraGenerators.count
        let letters = plackettBurman ? DefinitiveScreeningDesign.factorNames : TwoLevelFactorial.letters
        let factorNames = names ?? Array(letters.prefix(n))
        let factorLevels = levels ?? Array(repeating: [Cell.number(-1), .number(1)], count: n).flatMap { $0 }
        guard factorNames.count == n, factorLevels.count == 2 * n else {
            throw SigmaError.invalid("Укажите имя и два уровня для каждого фактора, включая добавленные.")
        }
        options.factors = factorNames.enumerated().map {
            TwoLevelFactorial.Factor($1, low: factorLevels[2 * $0], high: factorLevels[2 * $0 + 1])
        }
        return (try TwoLevelFactorial.make(options, cancellation: cancellation), save, brief)
    }

    private static func gageWorksheet(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (GageWorksheet.Plan, String?, Bool) {
        let dimensions = command.main.tokens.dropFirst()
        guard dimensions.count == 3 else {
            throw SigmaError.invalid("Укажите для GAWORKSHEET число деталей, операторов и повторений.")
        }
        let counts = try dimensions.map { try seriesInteger($0, sheet: sheet) }
        var options = GageWorksheet.Options()
        options.partCount = counts[0]
        options.operatorCount = counts[1]
        options.replicateCount = counts[2]
        options.order = .standard
        let keys = ["PARTS", "OPERATORS", "NSTANDARD", "TSTANDARD", "REFERENCE", "RANDOMIZE",
                    "WRANDOMIZE", "RSOPERATOR", "SORDER", "RORDER", "XMATRIX", "RTABLE"]
        var seen = Set<String>()
        var writes: [(GageWorksheet.Field, Token)] = []
        var prior: String?
        func cell(_ token: Token, in sheet: Worksheet) throws -> Cell? {
            if token.quoted { return .text(token.value) }
            if let key = try SessionCalculator.constantID(token), let value = sheet.resolvedConstant(key) { return value.cell }
            return (try scalarArgument(token, sheet: sheet)).map(Cell.number)
        }
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let failure = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для GAWORKSHEET.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw failure }
            switch key {
            case "PARTS", "OPERATORS", "NSTANDARD", "TSTANDARD":
                let input: [Cell]
                if key != "OPERATORS", args.count == 1, let source = try find(args[0], in: sheet) {
                    input = try GageWorksheet.sourceValues(source)
                    if key == "NSTANDARD" || key == "TSTANDARD" { options.standardLevels = source.levelOrder }
                } else {
                    input = try args.map { token in
                        guard let value = try cell(token, in: sheet), value != .missing else { throw failure }
                        return value
                    }
                }
                guard !input.isEmpty else { throw failure }
                switch key {
                case "PARTS": options.partNames = input.map(GageWorksheet.identifier)
                case "OPERATORS": options.operatorNames = input.map(GageWorksheet.identifier)
                default:
                    guard options.standards == nil, input.allSatisfy({ ($0.number != nil) == (key == "NSTANDARD") }) else { throw failure }
                    options.study = .attribute
                    options.standards = input
                }
            case "REFERENCE":
                guard prior == "NSTANDARD" || prior == "TSTANDARD", args.count == 1,
                      let reference = try cell(args[0], in: sheet), reference != .missing,
                      (reference.number != nil) == (prior == "NSTANDARD") else { throw failure }
                options.reference = reference
            case "RANDOMIZE", "WRANDOMIZE":
                guard options.order == .standard, args.count <= 1 else { throw failure }
                options.order = key == "RANDOMIZE" ? .all : .within
                if let seed = args.first {
                    guard let value = try scalarArgument(seed, sheet: sheet) else { throw failure }
                    options.base = value == 0 ? nil : abs(value)
                }
            case "RSOPERATOR":
                guard prior == "WRANDOMIZE", args.isEmpty else { throw failure }
                options.order = .withinRandomOperators
            case "SORDER", "RORDER":
                guard args.count == 1 else { throw failure }
                writes.append((key == "SORDER" ? .standardOrder : .run, args[0]))
            case "XMATRIX":
                guard (2...3).contains(args.count) else { throw failure }
                writes += Array(zip([.part, .appraiser, .reference], args))
            default:
                guard args.isEmpty else { throw failure }
            }
            prior = key
        }
        guard !writes.contains(where: { $0.0 == .reference }) || options.standards != nil else {
            throw SigmaError.invalid("Для третьего столбца XMATRIX задайте NSTANDARD или TSTANDARD.")
        }
        let plan = try GageWorksheet.make(options, cancellation: cancellation)
        let ids = try writes.map { try destination($0.1, in: &sheet) }
        if !ids.isEmpty {
            let columns = zip(writes, ids).map { plan.column($0.0.0, id: $0.1) }
            try sheet.storeAnalysisColumns(columns, replacing: ids)
        }
        return (plan, ids.last, seen.contains("RTABLE"))
    }

    private static func expandedGageStudy(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (ExpandedGage.Result, String?) {
        let main = command.main.tokens
        guard main.count >= 4, !main[2].quoted, main[2].value == "=" else {
            throw SigmaError.invalid("Задайте формулу MGAGE, например MGAGE C4 = C1 | C2 | C3.")
        }
        let response = try column(main[1], in: sheet)
        var parts: String?, operators: String?, fixed = Set<String>(), partTerms: [Token] = []
        var options = ExpandedGage.Options()
        var uncertainty = GageVDA5.Options()
        var marked = Set<String>()
        var requested = Set<ExpandedGage.Section>()
        var writes: [(ExpandedGage.Statistic, Token)] = []
        let numeric = ["STUDYVAR", "SIGMA", "TOLER", "LSL", "USL", "PVALUE"]
        let notes = ["GAGE", "DATE", "USER", "MISC", "TITLE"]
        let vda = ["RESOLUTION", "CALIBRATION", "LINEARITY", "REST", "REPEATABILITY", "BIAS"]
        let storage: [String: [ExpandedGage.Statistic]] = [
            "SVARCOMP": [.variance, .contribution], "SSTDDEV": [.sd], "SSTUDYVAR": [.study, .percentStudy],
            "SPROCESS": [.percentProcess], "STOLERANCE": [.percentTolerance]
        ]
        let factorKeys = ["PARTS", "OPERATORS", "FIXED", "GXBARR", "GFMAIN", "GFINT"]
        let switches = ["VHIST", "VSTUDY", "NOPCONTRIBUTION", "NOPSTUDYVAR", "VDA5", "SEPARATE"]
        let keys = factorKeys + numeric + notes + vda + Array(storage.keys) + switches + ["VARPART"]
            + ExpandedGage.Section.allCases.map(\.rawValue)
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = Array(line.tokens.dropFirst())
            let invalid = AtLine(number: line.number, detail: "Проверьте подкоманду \(line.verb) для MGAGE.")
            guard !line.tokens[0].quoted,
                  let key = keys.first(where: { $0 == line.verb }) ?? keys.first(where: { $0.prefix(4) == line.verb }),
                  marked.insert(key).inserted else { throw invalid }
            if factorKeys.contains(key) {
                guard !args.isEmpty else { throw invalid }
                let ids = try args.map { try column($0, in: sheet).id }
                guard Set(ids).count == ids.count else { throw invalid }
                switch key {
                case "PARTS":
                    guard ids.count == 1 else { throw invalid }
                    parts = ids[0]
                case "OPERATORS":
                    guard ids.count == 1 else { throw invalid }
                    operators = ids[0]
                case "FIXED": fixed = Set(ids)
                case "GXBARR":
                    guard ids.count <= 2 else { throw invalid }
                    options.chartFactors = ids
                case "GFMAIN": options.mainEffects = ids
                default:
                    guard ids.count >= 2 else { throw invalid }
                    options.interactions = ids
                }
            } else if key == "VARPART" {
                guard !args.isEmpty else { throw invalid }
                partTerms = args
            } else if let statistics = storage[key] {
                guard args.count == statistics.count else { throw invalid }
                writes += Array(zip(statistics, args))
            } else if numeric.contains(key) {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw invalid }
                switch key {
                case "STUDYVAR": options.gage.multiplier = value
                case "SIGMA": options.gage.historicalSigma = value
                case "TOLER": options.gage.tolerance = value
                case "LSL": options.gage.lowerSpec = value
                case "USL": options.gage.upperSpec = value
                default: options.gage.alpha = value > 0.999999 ? value / 100 : value
                }
            } else if notes.contains(key) {
                guard args.count == 1 else { throw invalid }
                let text: String?
                if args[0].quoted { text = args[0].value }
                else if key == "DATE", let id = try SessionCalculator.constantID(args[0]) { text = sheet.constants?[id]?.text }
                else { text = nil }
                guard let text else { throw invalid }
                if key == "TITLE" { options.gage.graphTitle = text }
                else { options.gage.notes[key] = text }
            } else if vda.contains(key) {
                guard marked.contains("VDA5") else { throw invalid }
                if key == "REST" { uncertainty.otherFactors = try gageFactors(args, sheet: sheet, error: invalid) }
                else {
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw invalid }
                    switch key {
                    case "RESOLUTION": uncertainty.resolution = value
                    case "CALIBRATION": uncertainty.calibration = value
                    case "LINEARITY": uncertainty.linearity = value
                    case "REPEATABILITY": uncertainty.referenceRepeatability = value
                    default: uncertainty.bias = value
                    }
                }
            } else {
                guard args.isEmpty else { throw invalid }
                switch key {
                case "VSTUDY": options.gage.useStudyVariation = true
                case "VHIST": options.gage.useStudyVariation = false
                case "NOPCONTRIBUTION": options.gage.showContribution = false
                case "NOPSTUDYVAR": options.gage.showStudyPercent = false
                case "SEPARATE": options.gage.separateCharts = true
                default:
                    if let section = ExpandedGage.Section(rawValue: key) { requested.insert(section) }
                }
            }
        }
        guard let parts, !marked.contains("VSTUDY") || !marked.contains("VHIST") else {
            throw SigmaError.invalid("Укажите PARTS и не сочетайте VSTUDY с VHIST.")
        }
        if marked.contains("VDA5") { options.gage.vda5 = uncertainty }
        if !requested.isEmpty {
            let graph = options.sections.intersection([.variation])
            options.sections = requested.union(graph)
        }
        let (factors, model) = try ExpandedGage.worksheetModel(Array(main.dropFirst(3)), in: sheet, fixed: fixed,
                                                             partVariation: partTerms)
        let result = try ExpandedGage.fit(response: response, factors: factors, partID: parts, operatorID: operators,
                                          model: model, options: options, cancellation: cancellation)
        let targets = writes.filter { statistic, _ in
            if statistic == .percentProcess { return options.gage.historicalSigma != nil }
            if statistic == .percentTolerance {
                return options.gage.tolerance != nil || options.gage.lowerSpec != nil || options.gage.upperSpec != nil
            }
            return true
        }
        let ids = try targets.map { try destination($0.1, in: &sheet) }
        if !ids.isEmpty { try sheet.storeNumericColumns(targets.map { result.storageColumn($0.0) }, replacing: ids) }
        return (result, ids.last)
    }

    private static func empStudy(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (EMP.Result, String?) {
        guard command.main.tokens.count == 1 else {
            throw SigmaError.invalid("Для WHEELER задайте PARTS и RESPONSE подкомандами.")
        }
        let columnKeys = ["PARTS", "OPERATORS", "RESPONSE"]
        let numericKeys = ["LSL", "USL", "SIGMA", "ALPHA", "INCREMENT"]
        let outputKeys = EMP.Storage.allCases.map(\.rawValue)
        let keys = columnKeys + numericKeys + outputKeys + ["ANOVA", "XBAR", "NODEFAULT"] + EMP.Section.allCases.map(\.rawValue)
        var options = EMP.Options()
        var columns: [String: Column] = [:]
        var requested = Set<EMP.Section>()
        var used = Set<String>()
        var outputs: [(EMP.Storage, Token)] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = clause.tokens.dropFirst()
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для WHEELER.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if columnKeys.contains(key) {
                guard args.count == 1, let token = args.first else { throw error }
                columns[key] = try column(token, in: sheet)
            } else if numericKeys.contains(key) {
                guard args.count == 1, let token = args.first, let value = try scalarArgument(token, sheet: sheet) else { throw error }
                switch key {
                case "LSL": options.lowerSpec = value
                case "USL": options.upperSpec = value
                case "SIGMA": options.historicalSigma = value
                case "ALPHA": options.decisionAlpha = value
                default: options.increment = value
                }
            } else if let statistic = EMP.Storage(rawValue: key) {
                guard args.count == 1, let token = args.first else { throw error }
                outputs.append((statistic, token))
            } else {
                guard args.isEmpty else { throw error }
                if let section = EMP.Section(rawValue: key) { requested.insert(section) }
            }
        }
        guard let parts = columns["PARTS"], let measurements = columns["RESPONSE"],
              !used.contains("ANOVA") || !used.contains("XBAR") else {
            throw SigmaError.invalid("Укажите PARTS и RESPONSE и выберите один метод WHEELER.")
        }
        if used.contains("XBAR") { options.method = .ranges }
        options.sections = used.contains("NODEFAULT") ? requested : EMP.Options.defaultSections.union(requested)
        let result = try EMP.fit(parts: parts, operators: columns["OPERATORS"], measurements: measurements,
                                 options: options, cancellation: cancellation)
        let values = outputs.map { result.storageColumn($0.0) }
        let ids = try outputs.map { try destination($0.1, in: &sheet) }
        if !values.isEmpty { try sheet.storeNumericColumns(values, replacing: ids) }
        return (result, ids.last)
    }

    private static func gageStudy(_ command: Command, verb: Verb, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (GageRR.Result, String?) {
        let nested = verb == .nestedGageRR
        guard command.main.tokens.count == 1 else {
            throw SigmaError.invalid("Для \(verb.rawValue) задайте PARTS и RESPONSE подкомандами.")
        }
        let columnKeys = ["PARTS", "OPERS", "RESPONSE"]
        let settings = ["STUDYVAR", "SIGMA", "TOLER", "LSL", "USL"] + (nested ? [] : ["PVALUE"])
        let display = ["VHIST", "VSTUDY", "SEPARATE", "NOPCONTRIBUTION", "NOPSTUDYVAR", "RISK", "VDA5"]
            + (nested ? [] : ["XBAR", "ANOVA"])
        let uncertainty = ["RESOLUTION", "CALIBRATION", "LINEARITY", "REST", "REPEATABILITY", "BIAS"]
        let notes = ["GAGE", "DATE", "USER", "GTOL", "MISC", "TITLE"]
        let storage = ["SVARCOMP", "SSTDEV", "SSTUDYVAR", "STOLERANCE", "SPROCESS", "SDISTINCT"]
        let keys = columnKeys + settings + display + uncertainty + notes + storage
        var columns: [String: Column] = [:]
        var options = GageRR.Options()
        var vda5 = GageVDA5.Options()
        if nested { options.design = .nested }
        var destinations: [(key: String, args: [Token])] = []
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(verb.rawValue).")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if columnKeys.contains(key) {
                guard args.count == 1 else { throw error }
                columns[key] = try column(args[0], in: sheet)
            } else if settings.contains(key) {
                guard args.count == 1, let values = try? capabilityValues(args, sheet: sheet, missing: false),
                      values.count == 1, let value = values[0] else { throw error }
                switch key {
                case "STUDYVAR": options.multiplier = value
                case "SIGMA": options.historicalSigma = value
                case "TOLER": options.tolerance = value
                case "LSL": options.lowerSpec = value
                case "USL": options.upperSpec = value
                default: options.alpha = value
                }
            } else if uncertainty.contains(key) {
                guard used.contains("VDA5") else { throw error }
                if key == "REST" {
                    vda5.otherFactors = try gageFactors(args, sheet: sheet, error: error)
                } else {
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                    switch key {
                    case "RESOLUTION": vda5.resolution = value
                    case "CALIBRATION": vda5.calibration = value
                    case "LINEARITY": vda5.linearity = value
                    case "REPEATABILITY": vda5.referenceRepeatability = value
                    default: vda5.bias = value
                    }
                }
            } else if notes.contains(key) {
                guard args.count == 1 else { throw error }
                let text: String?
                if args[0].quoted { text = args[0].value }
                else if key == "DATE", let id = try SessionCalculator.constantID(args[0]) {
                    text = sheet.constants?[id]?.text
                }
                else { text = nil }
                guard let text else { throw error }
                if key == "TITLE" { options.graphTitle = text }
                else { options.notes[key] = text }
            } else if storage.contains(key) {
                guard args.count == (["SVARCOMP", "SSTUDYVAR"].contains(key) ? 2 : 1) else { throw error }
                destinations.append((key, args))
            } else {
                guard args.isEmpty else { throw error }
            }
        }
        guard let parts = columns["PARTS"], let measurements = columns["RESPONSE"],
              !nested || columns["OPERS"] != nil,
              !used.isSuperset(of: ["ANOVA", "XBAR"]), !used.isSuperset(of: ["VHIST", "VSTUDY"]) else {
            let required = nested ? "PARTS, OPERS и RESPONSE" : "PARTS и RESPONSE"
            throw SigmaError.invalid("Укажите \(required) и проверьте параметры расчёта.")
        }
        options.method = used.contains("XBAR") ? .ranges : .anova
        if used.contains("VDA5") { options.vda5 = vda5 }
        if used.contains("RISK") {
            guard options.method == .anova, options.lowerSpec != nil || options.upperSpec != nil else {
                throw SigmaError.invalid("Для RISK выберите ANOVA и задайте хотя бы один предел спецификации.")
            }
            options.measureRisk = true
        }
        options.useStudyVariation = used.contains("VSTUDY")
        options.separateCharts = used.contains("SEPARATE")
        options.showContribution = !used.contains("NOPCONTRIBUTION")
        options.showStudyPercent = !used.contains("NOPSTUDYVAR")
        let result = try GageRR.fit(parts: parts, operators: columns["OPERS"], measurements: measurements,
                                    options: options, cancellation: cancellation)
        func output(_ name: String, _ values: [Double?]) -> Column {
            let cells = values.map { $0.map(Cell.number) ?? .missing }
            return Column(id: "", name: name, kind: .numeric,
                          values: cells + Array(repeating: .missing, count: result.components.count - cells.count),
                          storedRowCount: values.count)
        }
        let components = result.components
        let writes = destinations.flatMap { key, _ -> [Column] in
            switch key {
            case "SVARCOMP":
                return [output("VarComp", components.map(\.variance)), output("%Contribution", components.map(\.contribution))]
            case "SSTUDYVAR":
                return [output("Study Var", components.map(\.studyVariation)), output("%Study Var", components.map(\.studyPercent))]
            case "SSTDEV": return [output("SD", components.map(\.sigma))]
            case "STOLERANCE": return [output("%Tolerance", components.map(\.tolerancePercent))]
            case "SPROCESS": return [output("%Process", components.map(\.processPercent))]
            default: return [output("NDC", [result.distinctCategories.map(Double.init)])]
            }
        }
        let tokens = destinations.flatMap(\.args)
        let ids = try tokens.map { try destination($0, in: &sheet) }
        if !ids.isEmpty { try sheet.storeAnalysisColumns(writes, replacing: ids) }
        return (result, ids.last)
    }

    private static func automatedCapability(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (AutomatedCapability.Result, GraphExport?, String?) {
        typealias Method = AutomatedCapability.Method
        typealias Output = AutomatedCapability.Output
        typealias Format = GraphExport.RasterFormat
        let main = Array(command.main.tokens.dropFirst())
        guard main.count <= 2 else { throw SigmaError.invalid("Укажите столбец измерений и, при необходимости, подгруппы.") }
        var tokens = Array(main.prefix(1))
        var grouping = NormalCapability.Grouping.size(1)
        if main.count == 2 {
            if let raw = try scalarArgument(main[1], sheet: sheet) {
                guard let size = Int(exactly: raw), size > 0 else { throw SigmaError.invalid("Укажите положительный целый размер подгруппы.") }
                grouping = .size(size)
            } else {
                grouping = .identifiers(try column(main[1], in: sheet))
            }
        }
        let numeric = ["USPEC", "LSPEC", "TARGET", "TOLER", "ALPHA", "CONFIDENCE", "RESOLUTION"]
        let exclusive = [
            ["MTBINDEX", "ISOINDEX"], ["CSIXSIGMA", "CAIAGVDA"], ["PPERFORMANCE", "PCAPABILITY", "MPERFORMANCE"],
            ["PERCENT", "PPM"], ["ONECI", "TWOCI", "NOCI"]
        ]
        let flags = ["AUTO", "NOCHART"]
        let named = ["RSUBS", "TITLE", "WTITLE", "GSAVE"]
        let keys = numeric + exclusive.flatMap { $0 } + flags + named
            + Method.ordered.map(\.id) + Output.allCases.map(\.rawValue) + Format.allCases.map(\.rawValue)
        var options = AutomatedCapability.Options()
        var file: String?, format: Format?, dpi: Double?
        var writes: [(Output, Token)] = []
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ATCAPA.")
            let args = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if let method = Method.ordered.first(where: { $0.id == key }) {
                guard options.preferred == nil else { throw error }
                options.preferred = method
                let parameters = try args.map { token in
                    guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                    return value
                }
                if method == .parametric(.boxCox) {
                    guard parameters.count <= 1 else { throw error }
                    options.lambda = parameters.first
                } else if method == .parametric(.johnson), let family = parameters.first {
                    let kind: JohnsonTransformation.Family
                    switch family {
                    case 1: kind = .bounded
                    case 2: kind = .lognormal
                    case 3: kind = .unbounded
                    default: throw error
                    }
                    guard parameters.count == (kind == .lognormal ? 4 : 5) else { throw error }
                    options.johnson = .init(family: kind, gamma: parameters[1], eta: parameters[2], epsilon: parameters[3],
                                            lambda: kind == .lognormal ? nil : parameters[4])
                } else if !parameters.isEmpty { throw error }
            } else if let output = Output(rawValue: key) {
                guard args.count == 1 else { throw error }
                writes.append((output, args[0]))
            } else if let selected = Format(rawValue: key) {
                guard args.isEmpty, format == nil else { throw error }
                format = selected
            } else if numeric.contains(key) {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                switch key {
                case "USPEC": options.upper = value
                case "LSPEC": options.lower = value
                case "TARGET": options.target = value
                case "TOLER": options.tolerance = value
                case "ALPHA": options.alpha = value
                case "CONFIDENCE": options.confidenceLevel = value / 100
                default:
                    guard (36...600).contains(value) else { throw error }
                    dpi = value
                }
            } else {
                switch key {
                case "RSUBS":
                    guard main.isEmpty, !args.isEmpty else { throw error }
                    tokens = try expandColumns(args)
                    grouping = .acrossRows
                case "TITLE", "WTITLE":
                    guard args.count == 1, args[0].quoted else { throw error }
                    if key == "TITLE" { options.graphTitle = args[0].value }
                    else { options.windowTitle = args[0].value }
                case "GSAVE":
                    if args.isEmpty { file = "Minitab" }
                    else {
                        guard args.count == 1 else { throw error }
                        if args[0].quoted { file = args[0].value }
                        else if let id = try SessionCalculator.constantID(args[0]) { file = sheet.constants?[id]?.text }
                        guard let file, !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw error }
                    }
                default:
                    guard args.isEmpty else { throw error }
                }
            }
        }
        let aiag = used.contains("CAIAGVDA") || !used.isDisjoint(with: ["PPERFORMANCE", "PCAPABILITY", "MPERFORMANCE"])
        guard !tokens.isEmpty, exclusive.allSatisfy({ used.intersection($0).count <= 1 }), !aiag || !used.contains("CSIXSIGMA")
        else { throw SigmaError.invalid("Проверьте данные и взаимоисключающие параметры ATCAPA.") }
        options.automatic = used.contains("AUTO") || options.preferred == nil
        options.method = used.contains("ISOINDEX") ? .iso : .zScore
        options.percent = used.contains("PERCENT")
        options.showGraph = !used.contains("NOCHART")
        options.confidence = used.contains("ONECI") ? .one : used.contains("TWOCI") ? .two : .none
        if aiag {
            options.naming = used.contains("PCAPABILITY") ? .capability : used.contains("MPERFORMANCE") ? .machine : .performance
        }
        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty { format = Format.allCases.first(where: { $0.matches(suffix) }) }
            guard options.showGraph, suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Для GSAVE включите график и согласуйте расширение с форматом файла.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Укажите GSAVE для формата или разрешения графика.")
        }
        let columns = try tokens.map { try column($0, in: sheet) }
        let result = try AutomatedCapability.fit(columns, grouping: grouping, options: options, cancellation: cancellation)
        let ids = try writes.map { try destination($0.1, in: &sheet) }
        if !ids.isEmpty { try sheet.storeAnalysisColumns(writes.map { $0.0.column(for: result) }, replacing: ids) }
        let export = file.map { GraphExport(path: $0, plot: .automatedCapability(result, format: format ?? .png, dpi: dpi)) }
        return (result, export, ids.last)
    }

    private enum LifeTestStorage: String, CaseIterable {
        case time = "STIME", survival = "SURVPROBABILITY", survivalError = "SESURVPROBABILITY", survivalLimits = "CLSURVPROBABILITY"
        case failure = "CFPROBABILITY", failureError = "SECFPROBABILITY", failureLimits = "CLCFPROBABILITY"
        case hazard = "HAZARD", hazardTime = "HTIME"
        case percents = "PPERCENTS", percentile = "PERCENTILE", percentileError = "SEPERCENTILE", percentileLimits = "CLPERCENTILE"
        case parameters = "PARAM", parameterError = "SSEPARAM", parameterLimits = "CLPARAM"
        case covariance = "VCPARAM", logLikelihood = "LOGLIKELIHOOD"
    }

    private static func reliabilityLifeTest(_ command: Command, sheet: inout Worksheet, interval: Bool, cancellation: () throws -> Void)
        throws -> (ReliabilityLifeTest.Result, String?) {
        typealias Test = ReliabilityLifeTest
        var shared = command
        shared.subcommands = []
        var times: [Double] = [], percentiles: [Double] = []
        var tableChoices: Set<Test.Table> = [], plotChoices: Set<Test.Plot> = []
        var writes: [(LifeTestStorage, [Token])] = []
        var seen: Set<String> = []
        let special = ["TIMES", "PTILES", "ECFPROBABILITY", "NODEFAULTS", "NOPARAMETRIC", "DCPPLOT", "PANEL"]
            + Test.Table.allCases.map(\.rawValue) + Test.Plot.allCases.map(\.rawValue) + LifeTestStorage.allCases.map(\.rawValue)
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let key = clause.verb == "TPERCENTILES" ? "TPERCENTILE" : clause.verb
            let prefixes = special.filter { $0.hasPrefix(key) }
            guard let word = special.contains(key) ? key : (key.count >= 4 && prefixes.count == 1 ? prefixes.first : nil) else {
                shared.subcommands.append(clause)
                continue
            }
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(command.main.verb).")
            guard !clause.tokens[0].quoted, seen.insert(word).inserted else { throw error }
            if word == "TIMES" || word == "PTILES" {
                let values: [Double]
                if args.count == 1, let source = try find(args[0], in: sheet) {
                    guard source.kind == .numeric else { throw error }
                    values = source.sampleNumbers.compactMap { $0 }
                } else {
                    values = try ToleranceSampleSize.expandList(args.map(\.value)) {
                        guard let value = try scalarArgument(Token(value: $0), sheet: sheet) else { throw error }
                        return value
                    }
                }
                guard !values.isEmpty, values.allSatisfy(\.isFinite) else { throw error }
                if word == "TIMES" { times = values }
                else {
                    guard values.allSatisfy({ $0 > 0 && $0 < 100 }) else { throw error }
                    percentiles = values
                }
            } else if let write = LifeTestStorage(rawValue: word) {
                guard !args.isEmpty else { throw error }
                let targets = write == .covariance || write == .logLikelihood ? args : try expandColumns(args)
                writes.append((write, targets))
            } else {
                guard args.isEmpty else { throw error }
                if let table = Test.Table(rawValue: word) { tableChoices.insert(table) }
                if let plot = Test.Plot(rawValue: word) { plotChoices.insert(plot) }
            }
        }
        if seen.contains("NOPARAMETRIC") {
            let explicit = interval ? ["TURN", "ACTU"] : ["KMES", "INTB", "INTE", "ACTU"]
            if !shared.subcommands.contains(where: { explicit.contains(String($0.verb.prefix(4))) }) {
                shared.subcommands.append(.init(number: command.main.number,
                    tokens: [Token(value: interval ? "TURNBULL" : "KMESTIMATE")], ending: .period))
            }
        }
        var intervalInputs: [IntervalReliability.Input] = [], rightInputs: [ReliabilityDistributionID.Input] = []
        var warrantyStorage: [Column]?
        var competing = Test.FailureModes()
        var options: ReliabilityDistributionID.Options
        let mode: ReliabilityDistributionOverview.Mode, group: Column?
        if interval {
            let (causes, settings) = try parseIntervalFailureModes(&shared, sheet: sheet)
            let request = try intervalDistributionRequest(shared, sheet: sheet, overview: true)
            guard let requested = request.mode else { throw SigmaError.invalid("Выберите метод интервального анализа.") }
            mode = requested
            group = request.group
            intervalInputs = request.inputs
            warrantyStorage = request.warrantyStorage
            options = request.options
            competing = settings
            if !causes.isEmpty {
                guard (causes.count == 1 || causes.count == intervalInputs.count),
                      !shared.subcommands.contains(where: { $0.verb.hasPrefix("WDAT") }) else {
                    throw SigmaError.invalid("Для FMODE укажите общий столбец причин или по одному столбцу на выборку.")
                }
                for i in intervalInputs.indices { intervalInputs[i].failureMode = causes[causes.count == 1 ? 0 : i] }
            }
        } else {
            let request = try reliabilityDistributionRequest(shared, sheet: sheet, overview: true)
            guard let requested = request.mode else { throw SigmaError.invalid("Выберите метод анализа времени до отказа.") }
            mode = requested
            group = request.group
            options = request.options
            rightInputs = request.inputs
        }
        options.separate = options.separate || seen.contains("PANEL")
        options.percentiles = Set(Test.defaultPercentiles + percentiles).sorted()
        let isParametric: Bool = if case .parametric = mode { true } else { false }
        let parameterTables: Set<Test.Table> = [.parameters, .goodness, .percentiles]
        let comparisonTables: Set<Test.Table> = [.logRank, .logRankCovariance, .wilcoxon, .wilcoxonCovariance, .comparison]
        let nonparametricTables: Set<Test.Table> = comparisonTables.union([.actuarial, .hazard, .turnbull, .additionalTimes])
        let parametricStorage: Set<LifeTestStorage> = [.percents, .percentile, .percentileError, .percentileLimits,
                                                       .parameters, .parameterError, .parameterLimits, .covariance, .logLikelihood]
        let nonparametricStorage: Set<LifeTestStorage> = [.hazard, .hazardTime]
        guard isParametric ? tableChoices.isDisjoint(with: nonparametricTables) : tableChoices.isDisjoint(with: parameterTables),
              isParametric || (!plotChoices.contains(.probability) && !seen.contains("DCPPLOT") && percentiles.isEmpty),
              interval || tableChoices.isDisjoint(with: [.turnbull, .additionalTimes]),
              !interval || (!seen.contains("DCPPLOT") && tableChoices.isDisjoint(with: comparisonTables)),
              mode == .turnbull || !tableChoices.contains(.turnbull),
              mode == .intervalActuarial || !tableChoices.contains(.additionalTimes),
              mode != .turnbull || (!plotChoices.contains(.hazard) && tableChoices.isDisjoint(with: [.actuarial, .hazard])),
              writes.allSatisfy({ !(isParametric ? nonparametricStorage : parametricStorage).contains($0.0)
                  && (mode != .turnbull || !nonparametricStorage.contains($0.0)) }) else {
            throw SigmaError.invalid("Выбранный вывод \(command.main.verb) недоступен для этого метода.")
        }
        if tableChoices.contains(.actuarial), case .kaplanMeier = mode {
            throw SigmaError.invalid("TACTUARIAL требует INTBY или INTENDPOINTS.")
        }
        let cumulative = seen.contains("ECFPROBABILITY")
        let defaults = Test.defaultOutput(mode, multiple: rightInputs.count + intervalInputs.count > 1 || group != nil,
                                          failureProbability: cumulative)
        let tables = seen.contains("NODEFAULTS") ? tableChoices : defaults.0.union(tableChoices)
        let plots = seen.contains("NODEFAULTS") ? plotChoices : defaults.1.union(plotChoices)
        let result: Test.Result
        if interval {
            result = try Test.runIntervals(intervalInputs, by: group, mode: mode, options: options, times: times,
                failureProbability: cumulative, tables: tables, plots: plots, failureModes: competing, cancellation: cancellation)
        } else {
            result = try Test.run(rightInputs, by: group, mode: mode, options: options, times: times,
                failureProbability: cumulative, tables: tables, plots: plots, showCensored: seen.contains("DCPPLOT"),
                cancellation: cancellation)
        }
        var output: [(String, [Double?])] = [], destinations: [Token] = []
        func limits(_ values: [ReliabilityDistributionID.Estimate?]) -> [[Double?]] {
            let lower = values.map { $0?.lower }, upper = values.map { $0?.upper }
            switch options.confidenceSide {
            case .twoSided: return [lower, upper]
            case .lower: return [lower]
            case .upper: return [upper]
            }
        }
        let hazardRows = result.overview.samples.map { $0.riskTable.filter { $0.hazard != nil && $0.end != nil } }
        let candidates = result.overview.samples.map { $0.fit?.candidates.first }
        let percentEstimates = result.systemPercentiles ?? candidates.map { $0?.percentiles ?? [] }
        var lastColumn: String?
        for (write, tokens) in writes {
            try cancellation()
            if write == .logLikelihood || write == .covariance {
                guard tokens.count == candidates.count, Set(tokens.map { $0.value.uppercased() }).count == tokens.count else {
                    throw SigmaError.invalid("Для \(write.rawValue) укажите по одному отдельному назначению на выборку.")
                }
                for (fit, token) in zip(candidates, tokens) {
                    if write == .logLikelihood {
                        guard let id = try SessionCalculator.constantID(token), let value = fit?.inference?.logLikelihood else {
                            throw SigmaError.invalid("LOGLIKELIHOOD требует константу K и оценку правдоподобия.")
                        }
                        try sheet.storeValue(.init(cells: [.number(value)], kind: .numeric, isScalar: true), at: "K\(id)")
                    } else {
                        guard let id = try matrixNumber(token, in: sheet), let fit, let columns = parameterCovariance(fit) else {
                            throw SigmaError.invalid("VCPARAM требует матрицу M и ковариацию параметров.")
                        }
                        try sheet.storeMatrix(columns, id: id)
                    }
                }
                continue
            }
            let values: [[Double?]]
            switch write {
            case .time:
                let rows = result.probabilities.map { $0.map { Optional($0.time) } }
                if let first = rows.first, tokens.count == 1, rows.allSatisfy({ $0 == first }) {
                    values = [first]
                } else { values = rows }
            case .survival, .failure, .survivalError, .failureError, .survivalLimits, .failureLimits:
                let useFailure = [LifeTestStorage.failure, .failureError, .failureLimits].contains(write)
                let estimates = result.probabilities.map { $0.map { useFailure ? $0.failure : $0.survival } }
                switch write {
                case .survivalLimits, .failureLimits: values = estimates.flatMap(limits)
                case .survivalError, .failureError: values = estimates.map { $0.map { $0?.standardError } }
                default: values = estimates.map { $0.map { $0?.value } }
                }
            case .hazard: values = hazardRows.map { $0.map(\.hazard) }
            case .hazardTime: values = hazardRows.map { $0.map { row in row.end.map { row.start + ($0 - row.start) / 2 } } }
            case .percents: values = [options.percentiles.map(Optional.some)]
            case .percentile: values = percentEstimates.map { $0.map { $0?.value } }
            case .percentileError:
                guard result.systemPercentiles == nil else {
                    throw SigmaError.invalid("При нескольких причинах отказа для процентилей доступны PERCENTILE и CLPERCENTILE.")
                }
                values = percentEstimates.map { $0.map { $0?.standardError } }
            case .percentileLimits: values = percentEstimates.flatMap(limits)
            case .parameters: values = candidates.map { $0?.parameters.map(Optional.some) ?? [] }
            case .parameterError: values = candidates.map { $0?.inference?.parameters.map(\.standardError) ?? [] }
            case .parameterLimits: values = candidates.flatMap { limits($0?.inference?.parameters.map(Optional.some) ?? []) }
            case .covariance, .logLikelihood: throw SigmaError.invalid("Проверьте назначение \(write.rawValue).")
            }
            guard values.count == tokens.count, values.allSatisfy({ !$0.isEmpty }) else {
                throw SigmaError.invalid("Проверьте выходные столбцы \(write.rawValue) и наличие оценок для записи.")
            }
            output += values.map { (write.rawValue, $0) }
            destinations += tokens
        }
        if let columns = warrantyStorage {
            try sheet.storeAnalysisColumns(columns)
            lastColumn = sheet.columns.last?.id
        }
        guard let rows = output.map({ $0.1.count }).max() else { return (result, lastColumn) }
        guard rows <= WorkbookReading.maxCells / output.count else {
            throw SigmaError.invalid("Превышен лимит размера листа.")
        }
        let columns = output.map { name, values in
            let cells = values.map { $0.map(Cell.number) ?? .missing }
            return Column(id: "", name: name, kind: .numeric,
                          values: cells + Array(repeating: .missing, count: rows - cells.count),
                          storedRowCount: cells.count)
        }
        let ids = try store(columns, in: &sheet, at: destinations[...])
        return (result, ids.last)
    }

    private static func parameterCovariance(_ fit: ReliabilityDistributionID.Candidate) -> [Column]? {
        guard let matrix = fit.inference?.covariance, matrix.count == fit.parameters.count else { return nil }
        let weibull = fit.model == .weibull || fit.model == .shiftedWeibull
        let exponential = fit.model == .exponential || fit.model == .shiftedExponential
        let variables = fit.parameters.enumerated().map { index, value -> (Int, Double) in
            if weibull, index < 2 { return (1 - index, index == 0 ? -value : value) }
            if exponential, index == 0 { return (0, value) }
            return (index, index == 1 ? value : 1)
        }
        return variables.map { j, b in
            Column(id: "", name: "VCPARAM", kind: .numeric, values: variables.map { i, a in .number(a * b * matrix[i][j]) })
        }
    }

    private static func parseIntervalFailureModes(_ command: inout Command, sheet: Worksheet)
        throws -> ([Column], ReliabilityLifeTest.FailureModes) {
        var options = ReliabilityLifeTest.FailureModes(), columns: [Column] = []
        options.showComponents = false
        let keys = ["FMODE", "KEEP", "ELIMINATE", "MIDPOINT", "RPOINT", "LPOINT", "CDISTRIBUTION", "RINDANALYSES"]
        var seen: Set<String> = [], regular: [SessionSyntax.Line] = []
        for clause in command.subcommands {
            guard let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }) else {
                regular.append(clause)
                continue
            }
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для LTABLE.")
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw error }
            func level(_ token: Token) throws -> Cell {
                if !token.quoted, let numeric = try scalarArgument(token, sheet: sheet) { return .number(numeric) }
                guard !token.value.isEmpty else { throw error }
                return .text(token.value)
            }
            switch key {
            case "FMODE":
                columns = try expandColumns(args).map { try column($0, in: sheet) }
                guard !columns.isEmpty, columns.count <= 50 else { throw error }
            case "KEEP", "ELIMINATE":
                guard !args.isEmpty, !(seen.contains("KEEP") && seen.contains("ELIMINATE")) else { throw error }
                let labels = Set(try args.map(level))
                if key == "KEEP" { options.keep = labels } else { options.eliminate = labels }
            case "MIDPOINT", "LPOINT", "RPOINT":
                guard args.isEmpty, ["MIDPOINT", "LPOINT", "RPOINT"].filter(seen.contains).count == 1 else { throw error }
                options.endpoint = key == "LPOINT" ? .lower : key == "RPOINT" ? .upper : .midpoint
            case "CDISTRIBUTION":
                guard !args.isEmpty, args.count.isMultiple(of: 2) else { throw error }
                for index in stride(from: 0, to: args.count, by: 2) {
                    let mode = try level(args[index])
                    let name = args[index + 1].value.uppercased()
                    guard let model = ReliabilityDistributionID.models.first(where: { $0.rawValue == name }),
                          options.distributions.updateValue(model, forKey: mode) == nil else { throw error }
                }
            default:
                guard args.isEmpty else { throw error }
                options.showComponents = true
            }
        }
        guard seen.isEmpty || !columns.isEmpty else { throw SigmaError.invalid("Подкоманды причин отказа требуют FMODE.") }
        command.subcommands = regular
        return (columns, options)
    }

    private static func coxRegression(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (CoxRegression.Result, String?) {
        let syntax = AtLine(number: command.main.number, detail: "В COXREGRESSION укажите отклик и предикторы подкомандами.")
        guard command.main.tokens.count == 1 else { throw syntax }
        var options = CoxRegression.Options()
        var response: Column?, entry: Column?, censor: Column?, subject: Column?, cluster: Column?, indicator: Token?
        var continuous: [Column] = [], categorical: [Column] = [], strata: [Column] = [], profileColumns: [Column] = []
        var arjas: [Column] = [], variables: [Column] = []
        var terms: [RegressionTerm]?, references: [String: Cell] = [:], profiles: [[Token]] = []
        var currentTable: CoxRegression.Table?
        var selection = CoxRegression.Selection(method: .forward)
        var selectionMethod: CoxRegression.Selection.Method?
        var destinations: [(CoxRegression.Output, [Token])] = [], matrices: [(CoxRegression.MatrixOutput, Int)] = []
        var seen = Set<String>(), tables = Set<CoxRegression.Table>()
        let flags = ["CPIF", "BRESLOW", "EFFECT", "WALD", "LRT", "SCOTEST", "NODEFAULT", "GSURVIVAL", "GDEVIANCE", "GANDERSEN", "CLOGLOG", "LOG", "KMESTIMATES", "RANK", "IDENTITY",
                     "AICCORRECTED", "BICRITERION", "NOHIERARCHICAL", "HIERARCHICAL", "ALWAYS", "ATEND", "SINGLE",
                     "MULTIPLE", "CATONLY", "ALLTERMS", "FULL", "NOFULL"]
        let keys = flags + CoxRegression.Table.allCases.map(\.rawValue)
            + CoxRegression.Output.allCases.map(\.rawValue) + CoxRegression.MatrixOutput.allCases.map(\.rawValue)
            + CoxRegression.Selection.Method.allCases.filter { $0 != .validation }.map(\.rawValue)
            + ["AENTER", "AREMOVE", "ENTER", "FORCE", "GARJAS", "GVARIABLE", "RESPONSE", "ENTRYTIME", "CENSOR", "CVALUE", "CONTINUOUS", "CATEGORICAL", "STRATIFY", "TERMS", "REFERENCE",
               "CLUSTERID", "CASEID", "CONFIDENCE", "ITYPE", "ITERATIONS", "CTOLERANCE", "TOLERANCE", "INCREMENT",
               "LOCATION", "SCALE", "LEVELS", "CPREDICTOR", "KPREDICTORS"]
        func cell(_ token: Token, for column: Column, missingValue: Bool = false) throws -> Cell {
            if missingValue && token.quoted && token.value == "*" { return .missing }
            if column.kind == .text { return .text(token.value) }
            if column.kind == .dateSerial, token.quoted,
               let value = WorksheetDates.editedSerial(token.value, display: column.dateDisplay ?? .dateTime) { return .number(value) }
            guard let value = try scalarArgument(token, sheet: sheet) else { throw syntax }
            return .number(value)
        }
        for clause in command.subcommands {
            let verb = clause.verb, args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(verb) для COXREGRESSION.")
            let candidates = keys.filter { $0.hasPrefix(verb) }
            guard clause.tokens.first?.quoted == false,
                  let key = keys.contains(verb) ? verb : (verb.count >= 4 && candidates.count == 1 ? candidates.first : nil),
                  seen.insert(key).inserted || key == "KPREDICTORS" else { throw error }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                return value
            }
            func single() throws -> Double {
                guard args.count == 1 else { throw error }
                return try number(args[0])
            }
            func columns() throws -> [Column] {
                guard !args.isEmpty else { throw error }
                return try expandColumns(args).map { try column($0, in: sheet) }
            }
            func oneColumn() throws -> Column {
                guard args.count == 1 else { throw error }
                return try column(args[0], in: sheet)
            }
            if let method = CoxRegression.Selection.Method(rawValue: key) {
                guard args.isEmpty, selectionMethod == nil else { throw error }
                selectionMethod = method
            } else if let table = CoxRegression.Table(rawValue: key) {
                currentTable = table
                guard args.isEmpty else { throw error }
                tables.insert(table)
            } else if let output = CoxRegression.Output(rawValue: key) {
                destinations.append((output, try expandColumns(args)))
            } else if let output = CoxRegression.MatrixOutput(rawValue: key) {
                guard args.count == 1, let id = try matrixNumber(args[0], in: sheet), !matrices.contains(where: { $0.1 == id }) else { throw error }
                matrices.append((output, id))
            } else {
                if flags.contains(key), !args.isEmpty { throw error }
                switch key {
                case "RESPONSE": response = try oneColumn()
                case "ENTRYTIME": entry = try oneColumn()
                case "CENSOR": censor = try oneColumn()
                case "CVALUE":
                    guard args.count == 1 else { throw error }
                    indicator = args[0]
                case "CONTINUOUS": continuous = try columns()
                case "CATEGORICAL": categorical = try columns()
                case "STRATIFY": strata = try columns()
                case "TERMS": terms = try modelTerms(args, sheet: sheet, error: error)
                case "REFERENCE":
                    guard !args.isEmpty, args.count.isMultiple(of: 2) else { throw error }
                    for i in stride(from: 0, to: args.count, by: 2) {
                        let source = try column(args[i], in: sheet)
                        guard references[source.id] == nil else { throw error }
                        references[source.id] = try cell(args[i + 1], for: source)
                    }
                case "CPIF": options.countingProcess = true
                case "AENTER": selection.alphaEnter = try single()
                case "AREMOVE": selection.alphaRemove = try single()
                case "ENTER": selection.enter = try modelTerms(args, sheet: sheet, error: error)
                case "FORCE": selection.force = try modelTerms(args, sheet: sheet, error: error)
                case "AICCORRECTED": selection.useBIC = false
                case "BICRITERION": selection.useBIC = true
                case "NOHIERARCHICAL": selection.hierarchy = .none
                case "HIERARCHICAL", "ALWAYS": selection.hierarchy = .always
                case "ATEND": selection.hierarchy = .atEnd
                case "CATONLY": selection.categoricalOnly = true
                case "ALLTERMS": selection.categoricalOnly = false
                case "MULTIPLE": selection.addTogether = true
                case "SINGLE": selection.addTogether = false
                case "FULL", "NOFULL":
                    guard currentTable == .selection else { throw error }
                    selection.showDetails = key == "FULL"
                case "BRESLOW": options.ties = .breslow
                case "EFFECT": options.coding = .effects
                case "LOCATION": options.center = try args.map(number)
                case "SCALE": options.scale = try args.map(number)
                case "LEVELS": options.codingLevels = try args.map(number)
                case "CLUSTERID":
                    options.robust = true
                    if !args.isEmpty { cluster = try oneColumn() }
                case "CASEID": subject = try oneColumn()
                case "WALD": options.termTest = .wald
                case "LRT": options.termTest = .likelihood
                case "SCOTEST": options.termTest = .score
                case "CONFIDENCE": options.confidence = confidence(try single())
                case "ITYPE":
                    switch try single() {
                    case -1: options.side = .lower
                    case 0: options.side = .twoSided
                    case 1: options.side = .upper
                    default: throw error
                    }
                case "ITERATIONS":
                    guard let iterations = Int(exactly: try single()) else { throw error }
                    options.iterations = iterations
                case "CTOLERANCE":
                    guard args.count == 2 else { throw error }
                    options.likelihoodTolerance = try number(args[0])
                    options.estimateTolerance = try number(args[1])
                case "TOLERANCE": options.rankTolerance = try single()
                case "INCREMENT": options.increment = try args.map(number)
                case "NODEFAULT": options.tables = []
                case "GSURVIVAL": options.survivalPlot = true
                case "GDEVIANCE": options.deviancePlot = true
                case "GANDERSEN": options.andersenPlot = true
                case "GARJAS": arjas = try columns()
                case "GVARIABLE": variables = try columns()
                case "CPREDICTOR": profileColumns = try columns()
                case "KPREDICTORS": profiles.append(args)
                case "CLOGLOG":
                    guard currentTable == .survival else { throw error }
                    options.complementaryLogLog = true
                case "LOG":
                    if currentTable == .proportion { options.timeTransform = .logarithm }
                    else if currentTable == .survival { options.complementaryLogLog = false }
                    else { throw error }
                case "KMESTIMATES", "RANK", "IDENTITY":
                    guard currentTable == .proportion else { throw error }
                    options.timeTransform = key == "KMESTIMATES" ? .kaplanMeier : key == "RANK" ? .rank : .identity
                default: throw error
                }
            }
        }
        guard let response, seen.intersection(["WALD", "LRT", "SCOTEST"]).count <= 1,
              !options.andersenPlot || !strata.isEmpty, indicator == nil || censor != nil, profiles.isEmpty || profileColumns.isEmpty,
              profiles.isEmpty && profileColumns.isEmpty || options.survivalPlot else { throw syntax }
        options.tables.formUnion(tables)
        if let selectionMethod {
            selection.method = selectionMethod
            options.selection = selection
        }
        let predictors = continuous + categorical
        if !profileColumns.isEmpty {
            guard profileColumns.count == predictors.count,
                  let rows = profileColumns.map(\.dataRowCount).max(), (1...100).contains(rows) else { throw syntax }
            options.profiles = (0..<rows).map { row in profileColumns.map { row < $0.values.count ? $0.values[row] : .missing } }
        } else {
            options.profiles = try profiles.map { values in
                guard values.count == predictors.count else { throw syntax }
                return try zip(values, predictors).map { try cell($0, for: $1, missingValue: true) }
            }
        }
        let censorValue = try indicator.flatMap { token in try censor.map { try cell(token, for: $0) } }
        let input = CoxRegression.Input(response: response, entry: entry, censor: censor, censorValue: censorValue,
                                        continuous: continuous, categorical: categorical, strata: strata, subject: subject,
                                        cluster: cluster, arjas: arjas, variables: variables, references: references, terms: terms)
        let result = try CoxRegression.fit(input, options: options, cancellation: cancellation)
        var columns: [Column] = [], targets: [Token] = [], appended: [Column] = []
        for (output, names) in destinations {
            let values = try result.columns(for: output, cancellation: cancellation)
            if names.isEmpty { appended += values }
            else {
                guard names.count <= values.count else { throw syntax }
                columns += values.prefix(names.count)
                targets += names
            }
        }
        var stored = try storeRectangularResults(columns, in: &sheet, at: targets)
        if !appended.isEmpty {
            try sheet.storeAnalysisColumns(appended)
            stored = sheet.columns.last?.id
        }
        for (output, id) in matrices { try sheet.storeMatrix(result.columns(for: output), id: id) }
        return (result, stored)
    }

    private static func lifeRegression(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> ([LifeRegression.Result], String?) {
        let main = Array(command.main.tokens.dropFirst())
        let syntax = AtLine(number: command.main.number, detail: "Укажите LREGRESSION отклик = предикторы.")
        guard let equal = main.firstIndex(where: { !$0.quoted && $0.value == "=" }), equal > 0, equal < main.count - 1 else {
            throw syntax
        }
        let responses = try expandColumns(Array(main[..<equal])).map { try column($0, in: sheet) }
        let terms = try modelTerms(Array(main[(equal + 1)...]), sheet: sheet, error: syntax)
        var predictorIDs: [String] = []
        for id in terms.flatMap(\.predictorIDs) where !predictorIDs.contains(id) { predictorIDs.append(id) }
        let predictors = try predictorIDs.map { try column(Token(value: $0), in: sheet) }
        let distributions = LifeRegression.Distribution.allCases
        let sides: [String: LifeRegression.Side] = ["LOWCI": .lower, "UPCI": .upper, "TWOCI": .twoSided]
        let relationships: [String: LifeRegression.Relationship] = ["ARRHENIUS": .arrhenius, "INVTEMP": .inverseTemperature,
                                                                      "LN": .power, "LINEAR": .linear]
        let flags = ["SEND", "ECFPROBABILITY", "STEP", "CI", "PFAILURES", "ALLCI", "ONECI"]
        let families = Set(distributions.map(\.rawValue))
        let keys = Array(families) + Array(sides.keys) + Array(relationships.keys) + flags
            + LifeRegression.Graph.allCases.map(\.rawValue) + LifeRegression.Output.allCases.map(\.rawValue)
            + LifeRegression.StressGraph.allCases.map(\.rawValue)
            + ["FACTORS", "FREQUENCY", "CENSOR", "CVALUE", "ESTIMATE", "PTILES", "TIMES", "CONFIDENCE",
               "BRIEF", "ITERATION", "START", "SETS", "CTOLERANCE", "TOLERANCE", "REFERENCE", "VCCOEFFICIENT", "LOGLIKELIHOOD", "DVALUE"]
        var options = LifeRegression.Options(), seen: Set<String> = [], factors: Set<String> = [], references: [String: Cell] = [:]
        var graphs: Set<LifeRegression.Graph> = []
        var acceleration = LifeRegression.Acceleration(), graph: LifeRegression.StressGraph?, designValues: [Double] = []
        var frequencies: [Column] = [], censors: [Column] = [], starts: [[Double]] = [], fixed: [Double] = []
        var censorValue: Token?, profileTokens: [Token] = [], output: [(LifeRegression.Output, [Token])] = []
        var matrices: [Int] = [], constants: [Int] = []
        for clause in command.subcommands {
            let verb = clause.verb, args = Array(clause.tokens.dropFirst()), candidates = keys.filter { $0.hasPrefix(verb) }
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(verb) для LREGRESSION.")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.contains(verb) ? verb : (verb.count >= 4 && candidates.count == 1 ? candidates.first : nil)
            else { throw error }
            let scoped: String
            if key == "PTILES", graph == .relation { scoped = "RPLOT.PTILES" }
            else if key == "ONECI" || key == "ALLCI" {
                guard graph == .relation || graph == .fitted, let graph else { throw error }
                scoped = graph.rawValue + ".INTERVALS"
            } else { scoped = key }
            guard seen.insert(scoped).inserted else { throw error }
            func scalar(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                return value
            }
            func single() throws -> Double {
                guard args.count == 1 else { throw error }
                return try scalar(args[0])
            }
            func integer() throws -> Int {
                guard let value = Int(exactly: try single()) else { throw error }
                return value
            }
            func columns() throws -> [Column] {
                guard !args.isEmpty else { throw error }
                return try expandColumns(args).map { try column($0, in: sheet) }
            }
            func numbers(_ series: Column) throws -> [Double] {
                guard series.kind == .numeric, series.sampleNumbers.allSatisfy({ $0 != nil }) else { throw error }
                return series.sampleNumbers.compactMap { $0 }
            }
            func list() throws -> [Double] {
                guard !args.isEmpty else { throw error }
                if args.count == 1, let series = try find(args[0], in: sheet) { return try numbers(series) }
                return try args.map(scalar)
            }
            if let distribution = LifeRegression.Distribution(rawValue: key) {
                guard args.isEmpty else { throw error }
                options.distribution = distribution
            } else if let side = sides[key] {
                guard args.isEmpty else { throw error }
                options.side = side
            } else if let relationship = relationships[key] {
                guard args.isEmpty else { throw error }
                options.relationship = relationship
            } else if let diagnostic = LifeRegression.Graph(rawValue: key) {
                guard args.isEmpty else { throw error }
                graphs.insert(diagnostic)
                graph = nil
            } else if let stress = LifeRegression.StressGraph(rawValue: key) {
                guard args.isEmpty else { throw error }
                acceleration.graphs.insert(stress)
                graph = stress
            } else if let kind = LifeRegression.Output(rawValue: key) {
                guard !args.isEmpty else { throw error }
                output.append((kind, try expandColumns(args)))
            } else {
                if flags.contains(key), !args.isEmpty { throw error }
                switch key {
                case "SEND": break
                case "CI": options.graphConfidence = true
                case "FACTORS": factors = Set(try columns().map(\.id))
                case "FREQUENCY": frequencies = try columns()
                case "CENSOR": censors = try columns()
                case "CVALUE":
                    guard args.count == 1 else { throw error }
                    censorValue = args[0]
                case "ESTIMATE":
                    profileTokens = try expandColumns(args)
                    graph = nil
                case "PTILES":
                    if graph == .relation { acceleration.relationPercents = try list() }
                    else { options.percents = try list() }
                case "DVALUE": designValues = try list()
                case "PFAILURES": acceleration.showFailures = true
                case "ONECI", "ALLCI":
                    let intervals: LifeRegression.GraphIntervals = key == "ONECI" ? .selected : .all
                    if graph == .relation { acceleration.relationIntervals = intervals }
                    else { acceleration.fittedIntervals = intervals }
                case "TIMES": options.times = try list()
                case "ECFPROBABILITY": options.failureProbabilities = true
                case "CONFIDENCE": options.confidence = args.isEmpty ? 0.95 : confidence(try single())
                case "BRIEF": options.brief = try integer()
                case "ITERATION": options.iterations = try integer()
                case "START": starts = try columns().map(numbers)
                case "SETS": fixed = try list()
                case "CTOLERANCE":
                    guard args.count == 2 else { throw error }
                    options.likelihoodTolerance = try scalar(args[0])
                    options.coefficientTolerance = try scalar(args[1])
                case "TOLERANCE": options.rankTolerance = try single()
                case "REFERENCE":
                    guard !args.isEmpty, args.count.isMultiple(of: 2) else { throw error }
                    for index in stride(from: 0, to: args.count, by: 2) {
                        let series = try column(args[index], in: sheet), token = args[index + 1]
                        guard references[series.id] == nil else { throw error }
                        references[series.id] = series.kind == .text ? .text(token.value) : .number(try scalar(token))
                    }
                case "VCCOEFFICIENT":
                    matrices = try args.map { token in
                        guard let id = try matrixNumber(token, in: sheet) else { throw error }
                        return id
                    }
                    guard !matrices.isEmpty, Set(matrices).count == matrices.count else { throw error }
                case "LOGLIKELIHOOD":
                    constants = try args.map { token in
                        guard let id = try SessionCalculator.constantID(token) else { throw error }
                        return id
                    }
                    guard !constants.isEmpty, Set(constants).count == constants.count else { throw error }
                case "STEP": options.showSteps = true
                default: throw error
                }
            }
        }
        let interval = seen.contains("SEND")
        let count = interval ? responses.count / 2 : responses.count
        guard count > 0, !interval || responses.count.isMultiple(of: 2) && censors.isEmpty,
              censorValue == nil || !censors.isEmpty, seen.intersection(families).count <= 1,
              seen.intersection(sides.keys).count <= 1, seen.intersection(relationships.keys).count <= 1,
              [frequencies.count, censors.count, starts.count, fixed.count].allSatisfy({ [0, 1, count].contains($0) }),
              [matrices.count, constants.count].allSatisfy({ $0 == 0 || $0 == count }) else { throw syntax }
        if !graphs.isEmpty || !acceleration.graphs.isEmpty { options.graphs = graphs }
        if !acceleration.graphs.isEmpty {
            let numeric = predictors.filter { !factors.contains($0.id) }
            guard !numeric.isEmpty, (0...numeric.count).contains(designValues.count),
                  !acceleration.showFailures || acceleration.graphs.contains(.relation) else { throw syntax }
            acceleration.specializedAnalysis = true
            acceleration.design = Dictionary(uniqueKeysWithValues: zip(numeric.map(\.id), designValues))
            options.acceleration = acceleration
        } else if !designValues.isEmpty || acceleration.showFailures { throw syntax }

        if seen.contains("ESTIMATE") {
            options.predictObserved = profileTokens.isEmpty
            if options.percents.isEmpty, options.times.isEmpty { options.percents = [50] }
            let columns = try profileTokens.map { try find($0, in: sheet) }
            if !profileTokens.isEmpty, columns.allSatisfy({ $0 != nil }) {
                let sources = columns.compactMap { $0 }
                guard sources.count == predictors.count, let size = sources.map(\.dataRowCount).min(), size <= 10_000 else { throw syntax }
                options.profiles = (0..<size).compactMap { row in
                    let cells = sources.map { $0.values[row] }
                    return cells.contains(.missing) ? nil : cells
                }
            } else if !profileTokens.isEmpty {
                guard profileTokens.count == predictors.count else { throw syntax }
                let profile: [Cell] = try zip(predictors, profileTokens).map { series, token in
                    if series.kind == .text { return .text(token.value) }
                    guard let value = try scalarArgument(token, sheet: sheet) else { throw syntax }
                    return .number(value)
                }
                options.profiles = [profile]
            }
        }
        func repeated<T>(_ list: [T], _ index: Int) -> T? { list.isEmpty ? nil : list[list.count == 1 ? 0 : index] }
        var results: [LifeRegression.Result] = []
        for i in 0..<count {
            try cancellation()
            options.fixedShapeOrScale = repeated(fixed, i)
            options.start = repeated(starts, i)
            let censor = repeated(censors, i)
            let indicator: Cell?
            if let censorValue, let censor {
                if censor.kind == .text { indicator = .text(censorValue.value) }
                else if let value = try scalarArgument(censorValue, sheet: sheet) { indicator = .number(value) }
                else { throw syntax }
            } else { indicator = nil }
            let input = LifeRegression.Input(response: responses[i], end: interval ? responses[count + i] : nil,
                                             censor: censor, censorValue: indicator, frequency: repeated(frequencies, i),
                                             predictors: predictors, factors: factors, references: references, terms: terms)
            results.append(try LifeRegression.run(input, options: options, cancellation: cancellation))
        }
        var data: [Column] = [], destinations: [Token] = []
        for (kind, targets) in output {
            let columns = try results.flatMap { try $0.columns(for: kind) }
            data += columns
            if targets.count == columns.count { destinations += targets }
            else if targets.count == 1, !targets[0].quoted, let start = columnNumber(targets[0].value),
                    (1...2_048).contains(start), columns.count <= 2_049 - start {
                destinations += (start..<(start + columns.count)).map { Token(value: "C\($0)") }
            } else { throw syntax }
        }
        let stored = try storeRectangularResults(data, in: &sheet, at: destinations)
        for (id, result) in zip(matrices, results) { try sheet.storeMatrix(result.covarianceColumns(), id: id) }
        for (id, result) in zip(constants, results) { try sheet.storeValue(.scalar(result.logLikelihood), at: "K\(id)") }
        return (results, stored)
    }

    private static func probit(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (Probit.Result, String?) {
        let main = Array(command.main.tokens.dropFirst())
        guard let equal = main.firstIndex(where: { !$0.quoted && $0.value == "=" }), (1...2).contains(equal),
              (1...2).contains(main.count - equal - 1) else {
            throw SigmaError.invalid("Укажите PROBIT отклик [число испытаний] = нагрузка [фактор].")
        }
        let response = try column(main[0], in: sheet), stress = try column(main[equal + 1], in: sheet)
        var counts = equal == 2 ? try column(main[1], in: sheet) : nil
        var factor = main.count == equal + 3 ? try column(main[equal + 2], in: sheet) : nil
        let formats: [String: Probit.Format] = ["ST": .eventsTrials, "SF": .eventsOther, "FT": .otherTrials]
        let distributions: [String: Probit.Distribution] = ["NORMAL": .normal, "LNORMAL": .lognormal,
            "LOGISTIC": .logistic, "LLOGISTIC": .loglogistic, "WEIBULL": .weibull, "SEXTREMEVALUE": .extreme]
        let plotKeys: [String: Probit.Graph] = ["PPLOT": .probability, "SPLOT": .survival, "CFPLOT": .failure,
                                               "PPEARSON": .pearson, "PDEVIANCE": .deviance]
        let sides: [String: Probit.Side] = ["LOWCI": .lower, "UPCI": .upper, "TWOCI": .twoSided]
        let constants = ["NATRESPONSE", "SENATRESPONSE", "LOGLIKELIHOOD"]
        let flags = ["ECFPROBABILITY", "NAPPROXIMATION", "CI", "PANEL", "SEPARATE", "OPTC", "STEP"]
        let keywords = Array(formats.keys) + Array(distributions.keys) + Array(plotKeys.keys) + Array(sides.keys)
            + constants + flags + Probit.Output.allCases.map(\.rawValue)
            + ["FREQUENCY", "FACTOR", "PTILES", "STRESS", "HOSMER", "CONFIDENCE", "ITERATION", "START", "SETC",
               "REFERENCE", "CTOLERANCE", "BRIEF", "VCCOEFFICIENT"]
        var options = Probit.Options(), seen = Set<String>()
        options.format = equal == 1 ? .frequency : .eventsTrials
        options.graphConfidence = false
        var plots = Set<Probit.Graph>()
        var writes: [(Probit.Output, [Token])] = [], scalars: [(String, Int)] = [], references: [(Column, Cell)] = []
        var matrix: Int?
        for clause in command.subcommands {
            let args = Array(clause.tokens.dropFirst()), verb = clause.verb
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(verb) для PROBIT.")
            let matches = keywords.filter { $0.hasPrefix(verb) }
            guard clause.tokens.first?.quoted == false,
                  let key = keywords.contains(verb) ? verb : (verb.count >= 4 && matches.count == 1 ? matches.first : nil),
                  seen.insert(key).inserted else { throw error }
            func scalar(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                return value
            }
            func number() throws -> Double {
                guard args.count == 1 else { throw error }
                return try scalar(args[0])
            }
            func integer() throws -> Int {
                guard let value = Int(exactly: try number()) else { throw error }
                return value
            }
            func list() throws -> [Double] {
                guard !args.isEmpty else { throw error }
                if args.count == 1, let series = try find(args[0], in: sheet) {
                    guard series.kind == .numeric else { throw error }
                    return series.sampleNumbers.compactMap { $0 }
                }
                return try args.map(scalar)
            }
            if let format = formats[key] {
                guard args.isEmpty, equal == 2 else { throw error }
                options.format = format
            } else if let distribution = distributions[key] {
                guard args.isEmpty else { throw error }
                options.distribution = distribution
            } else if let plot = plotKeys[key] {
                guard args.isEmpty else { throw error }
                plots.insert(plot)
            } else if let side = sides[key] {
                guard args.isEmpty else { throw error }
                options.side = side
            } else if let output = Probit.Output(rawValue: key) {
                guard !args.isEmpty else { throw error }
                writes.append((output, try expandColumns(args)))
            } else if constants.contains(key) {
                guard args.count == 1, let id = try SessionCalculator.constantID(args[0]),
                      !scalars.contains(where: { $0.1 == id }) else { throw error }
                scalars.append((key, id))
            } else {
                if flags.contains(key), !args.isEmpty { throw error }
                switch key {
                case "FREQUENCY":
                    guard args.count == 1, equal == 1 else { throw error }
                    counts = try column(args[0], in: sheet)
                case "FACTOR":
                    guard args.count == 1, factor == nil else { throw error }
                    factor = try column(args[0], in: sheet)
                case "PTILES": options.additionalPercents = try list()
                case "STRESS": options.stresses = try list()
                case "ECFPROBABILITY": options.failureProbabilities = true
                case "HOSMER": options.hosmerGroups = try integer()
                case "NAPPROXIMATION": options.normalApproximation = true
                case "CONFIDENCE": options.confidence = args.isEmpty ? 0.95 : confidence(try number())
                case "CI": options.graphConfidence = true
                case "PANEL": options.layout = .panels
                case "SEPARATE": options.layout = .separate
                case "OPTC": options.estimateNatural = true
                case "SETC": options.natural = try number()
                case "ITERATION": options.iterations = try integer()
                case "START":
                    guard args.count == 1 else { throw error }
                    let values = try column(args[0], in: sheet)
                    guard values.kind == .numeric, values.sampleNumbers.allSatisfy({ $0 != nil }) else { throw error }
                    options.start = values.sampleNumbers.compactMap { $0 }
                case "REFERENCE":
                    guard [2, 4].contains(args.count) else { throw error }
                    for i in stride(from: 0, to: args.count, by: 2) {
                        let series = try column(args[i], in: sheet), token = args[i + 1]
                        let value: Cell
                        if series.kind == .text { value = .text(token.value) }
                        else { value = .number(try scalar(token)) }
                        references.append((series, value))
                    }
                case "CTOLERANCE":
                    guard args.count == 2 else { throw error }
                    options.likelihoodTolerance = try scalar(args[0])
                    options.coefficientTolerance = try scalar(args[1])
                case "BRIEF": options.brief = try integer()
                case "STEP": options.showSteps = true
                case "VCCOEFFICIENT":
                    guard args.count == 1, let id = try matrixNumber(args[0], in: sheet) else { throw error }
                    matrix = id
                default: throw error
                }
            }
        }
        guard seen.intersection(Set(formats.keys)).count <= 1, seen.intersection(Set(distributions.keys)).count <= 1,
              seen.intersection(Set(sides.keys)).count <= 1, seen.intersection(["PANEL", "SEPARATE"]).count <= 1,
              Set(references.map { $0.0.id }).count == references.count else {
            throw SigmaError.invalid("Проверьте формат, распределение и настройки PROBIT.")
        }
        for (series, value) in references {
            if series.id == response.id { options.event = value }
            else if series.id == factor?.id { options.reference = value }
            else { throw SigmaError.invalid("В REFERENCE можно указать отклик или фактор.") }
        }
        if !plots.isEmpty { options.graphs = plots }
        let result = try Probit.run(.init(response: response, counts: counts, stress: stress, factor: factor),
                                    options: options, cancellation: cancellation)
        var columns: [Column] = [], destinations: [Token] = []
        for (output, names) in writes {
            let values = try result.columns(for: output, cancellation: cancellation)
            let targets: [Token]
            if names.count == values.count { targets = names }
            else if names.count == 1, !names[0].quoted, let start = columnNumber(names[0].value),
                    (1...2_048).contains(start), values.count <= 2_049 - start {
                targets = (start..<(start + values.count)).map { Token(value: "C\($0)") }
            } else { throw SigmaError.invalid("Проверьте число выходных столбцов \(output.rawValue).") }
            columns += values
            destinations += targets
        }
        let stored = try storeRectangularResults(columns, in: &sheet, at: destinations)
        if let matrix { try sheet.storeMatrix(result.covarianceColumns(), id: matrix) }
        for (key, id) in scalars {
            let value = key == "NATRESPONSE" ? result.natural.value : key == "SENATRESPONSE" ? result.natural.standardError : result.logLikelihood
            try sheet.storeValue(.scalar(value), at: "K\(id)")
        }
        return (result, stored)
    }

    private static func growthRequest(_ command: Command, sheet: Worksheet, parametric: Bool)
        throws -> (inputs: [RepairableGrowth.Input], group: Column?, options: ParametricGrowth.Options, seen: Set<String>, writes: [(String, [Token])]) {
        var options = ParametricGrowth.Options(), seen: Set<String> = []
        var group: Column?, columns: [String: [Column]] = [:], writes: [(String, [Token])] = []
        let title = parametric ? "PGROWTH" : "NGROWTH"
        let plots = parametric ? ["GMCFPLOT", "GDUANEPLOT", "GTTTPLOT", "GEVENTPLOT"] : ["GMCFPLOT", "GDMCPLOT", "GEVENTPLOT"]
        let side = ["LOWCI", "UPCI", "TWOCI"]
        let stores = parametric ? ParametricGrowth.Storage.allCases.map(\.rawValue)
            : ["MCF", "TMCF", "SEMCF", "CLMCF", "DMCF", "TDMCF", "SEDMCF", "CLDMCF"]
        let named = ["SYSTEM", "RETIREMENT"] + (parametric ? ["FREQ"] : ["NSYSTEMS", "COST"])
        let controls = ["SEND", "TIMETRUNCATE", "PANEL", "SEPARATE", "CI"]
            + (parametric ? ["DFREQ", "GONE", "CMLE", "LSXY", "STEP"] : ["DCOST"])
        let keys = stores + named + controls + plots + side + ["BY", "RVALUE", "CONFIDENCE", "XMINIMUM", "XMAXIMUM", "XLABEL"]
            + (parametric ? ["SETSHAPE", "START", "ITERATION"] : [])
        for clause in command.subcommands {
            let key = clause.verb, args = Array(clause.tokens.dropFirst())
            let matches = keys.filter { $0.hasPrefix(key) }
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(key) для \(title).")
            guard let word = keys.contains(key) ? key : (key.count >= 4 && matches.count == 1 ? matches.first : nil),
                  clause.tokens.first?.quoted == false, seen.insert(word).inserted else { throw error }
            func scalar() throws -> Double {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                return value
            }
            if stores.contains(word) {
                guard !args.isEmpty else { throw error }
                writes.append((word, try expandColumns(args)))
            } else if named.contains(word) {
                guard !args.isEmpty else { throw error }
                columns[word] = try expandColumns(args).map { try column($0, in: sheet) }
            } else if controls.contains(word) || plots.contains(word) || side.contains(word) {
                guard args.isEmpty else { throw error }
            } else {
                switch word {
                case "BY":
                    guard args.count == 1 else { throw error }
                    group = try column(args[0], in: sheet)
                case "RVALUE":
                    guard args.count == 1 else { throw error }
                    options.data.retirementValue = try scalarArgument(args[0], sheet: sheet).map(Cell.number) ?? .text(args[0].value)
                case "CONFIDENCE": options.data.confidence = try confidence(args.isEmpty ? nil : scalar())
                case "XMINIMUM": options.data.xMinimum = try scalar()
                case "XMAXIMUM": options.data.xMaximum = try scalar()
                case "XLABEL":
                    guard args.count == 1, !args[0].value.isEmpty else { throw error }
                    options.data.xLabel = args[0].value
                case "SETSHAPE": options.fixedShape = try scalar()
                case "ITERATION":
                    guard let count = Int(exactly: try scalar()) else { throw error }
                    options.iterations = count
                case "START":
                    guard !args.isEmpty else { throw error }
                    options.starts = try args.map {
                        guard let value = try scalarArgument($0, sheet: sheet) else { throw error }
                        return value
                    }
                default: throw error
                }
            }
        }
        let data = try expandColumns(Array(command.main.tokens.dropFirst())).map { try column($0, in: sheet) }
        let width = seen.contains("SEND") ? 2 : 1
        let count = data.count / width
        guard (1...50).contains(count), data.count.isMultiple(of: width),
              columns.values.allSatisfy({ $0.count == count || $0.count == 1 }),
              seen.intersection(side).count <= 1, seen.intersection(["PANEL", "SEPARATE"]).count <= 1,
              seen.intersection(["CMLE", "LSXY"]).count <= 1 else {
            throw SigmaError.invalid("Проверьте число входных столбцов, графики и вид доверительного интервала \(title).")
        }
        options.data.timeTruncated = seen.contains("TIMETRUNCATE")
        options.data.eventCosts = seen.contains(parametric ? "DFREQ" : "DCOST")
        options.data.plotConfidence = seen.contains("CI")
        if seen.contains("PANEL") { options.data.layout = .panels }
        if seen.contains("SEPARATE") { options.data.layout = .separate }
        if seen.contains("LOWCI") { options.data.side = .lower }
        if seen.contains("UPCI") { options.data.side = .upper }
        if seen.contains("CMLE") { options.method = .conditional }
        if seen.contains("LSXY") { options.method = .leastSquares }
        options.showSteps = seen.contains("STEP")
        options.bySystem = seen.contains("GONE")
        if !seen.isDisjoint(with: plots) {
            options.data.curvePlot = seen.contains("GMCFPLOT")
            options.data.eventPlot = seen.contains("GEVENTPLOT")
            options.data.differencePlot = seen.contains("GDMCPLOT")
            options.duanePlot = seen.contains("GDUANEPLOT")
            options.tttPlot = seen.contains("GTTTPLOT")
        }
        let inputs = (0..<count).map { index in
            func source(_ name: String) -> Column? {
                columns[name].map { $0[$0.count == 1 ? 0 : index] }
            }
            return RepairableGrowth.Input(start: data[index * width], end: width == 2 ? data[index * width + 1] : nil,
                                system: source("SYSTEM"), systemsAtRisk: source("NSYSTEMS"),
                                retirement: source("RETIREMENT"), cost: source(parametric ? "FREQ" : "COST"))
        }
        return (inputs, group, options, seen, writes)
    }

    private static func nonparametricGrowth(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (RepairableGrowth.Result, String?) {
        let (inputs, group, request, seen, writes) = try growthRequest(command, sheet: sheet, parametric: false)
        let options = request.data
        let result = try RepairableGrowth.run(inputs, by: group, options: options, cancellation: cancellation)
        if seen.contains("GDMCPLOT"), result.comparisons.isEmpty {
            throw SigmaError.invalid("Для графика разностей требуются две кривые роста.")
        }
        var destinations: [Token] = [], output: [Column] = []
        for (name, tokens) in writes {
            let series = name.contains("DMCF") ? result.comparisons.map(\.points) : result.curves.map(\.points)
            let data: [[Double?]] = series.flatMap { points in
                if name.hasPrefix("CL") {
                    var limits: [[Double?]] = []
                    if options.side != .upper { limits.append(points.map { $0.estimate.lower }) }
                    if options.side != .lower { limits.append(points.map { $0.estimate.upper }) }
                    return limits
                }
                if name.hasPrefix("SE") { return [points.map { $0.estimate.standardError }] }
                if name.hasPrefix("T") { return [points.map { $0.time }] }
                return [points.map { $0.estimate.value }]
            }
            guard data.count == tokens.count, data.contains(where: { !$0.isEmpty }) else {
                throw SigmaError.invalid("Проверьте выходные столбцы \(name) и наличие оценок для записи.")
            }
            output += data.map { values in
                Column(id: "", name: name, kind: .numeric,
                       values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: values.count)
            }
            destinations += tokens
        }
        return (result, try storeRectangularResults(output, in: &sheet, at: destinations))
    }

    private static func parametricGrowth(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (ParametricGrowth.Result, String?) {
        let (inputs, group, options, _, writes) = try growthRequest(command, sheet: sheet, parametric: true)
        let result = try ParametricGrowth.run(inputs, by: group, options: options, cancellation: cancellation)
        var destinations: [Token] = [], output: [Column] = []
        for (key, tokens) in writes {
            guard let outputKind = ParametricGrowth.Storage(rawValue: key) else { throw Statistics.rangeError }
            let columns = try result.columns(for: outputKind, cancellation: cancellation)
            guard columns.count == tokens.count else {
                throw SigmaError.invalid("Проверьте число выходных столбцов \(key).")
            }
            output += columns
            destinations += tokens
        }
        return (result, try storeRectangularResults(output, in: &sheet, at: destinations))
    }

    private static func storeRectangularResults(_ columns: [Column], in sheet: inout Worksheet, at destinations: [Token]) throws -> String? {
        guard let rows = columns.map({ $0.values.count }).max() else { return nil }
        guard rows <= WorkbookReading.maxCells / columns.count else { throw Statistics.rangeError }
        var output = columns
        for index in output.indices {
            output[index].values += Array(repeating: .missing, count: rows - output[index].values.count)
        }
        return try store(output, in: &sheet, at: destinations[...]).last
    }

    private static func warrantyPrediction(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (WarrantyPrediction.Result, String?) {
        var options = WarrantyPrediction.Options(), frequency: Column?
        var seen: Set<String> = []
        var output: [(String, [Token])] = []
        let models = ReliabilityDistributionID.models
        let methods = ["MLE", "LSXY", "ESTIMATES"], sides = ["LOWCI", "UPCI", "TWOCI"]
        let graphs = ["GPFPLOT", "GPCPLOT", "GCI"]
        let stores = ["SPFAILURES", "SPCOST", "SCLFAILURES", "SCLCOST"]
        let keys = models.map(\.rawValue) + methods + sides + graphs + stores
            + ["FREQUENCY", "PREDICT", "PRODUCTION", "WLENGTH", "COST", "CONFIDENCE"]
        let inputs = try expandColumns(Array(command.main.tokens.dropFirst()))
        try require(.warrantyPrediction, inputs.count, allowed: [2])
        let start = try column(inputs[0], in: sheet), end = try column(inputs[1], in: sheet)
        for clause in command.subcommands {
            let key = clause.verb, args = Array(clause.tokens.dropFirst())
            let matches = keys.filter { $0.hasPrefix(key) }
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(key) для WPREDICTIONS.")
            guard let word = keys.contains(key) ? key : (key.count >= 4 && matches.count == 1 ? matches.first : nil),
                  clause.tokens.first?.quoted == false, seen.insert(word).inserted else { throw error }
            func scalar() throws -> Double {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                return value
            }
            func values(_ source: Column) throws -> [Double] {
                guard source.kind == .numeric,
                      source.sampleNumbers.allSatisfy({ $0 != nil }) else { throw error }
                return source.sampleNumbers.compactMap { $0 }
            }
            if let model = models.first(where: { $0.rawValue == word }) {
                guard args.isEmpty, seen.intersection(models.map(\.rawValue)).count == 1 else { throw error }
                options.model = model
            } else if stores.contains(word) {
                guard !args.isEmpty else { throw error }
                output.append((word, try expandColumns(args)))
            } else {
                switch word {
                case "FREQUENCY", "ESTIMATES":
                    guard args.count == 1 else { throw error }
                    let source = try column(args[0], in: sheet)
                    if word == "FREQUENCY" { frequency = source }
                    else { options.estimates = try values(source) }
                case "MLE", "LSXY", "LOWCI", "UPCI", "TWOCI", "GPFPLOT", "GPCPLOT", "GCI":
                    guard args.isEmpty else { throw error }
                case "PREDICT":
                    guard let count = try Int(exactly: scalar()) else { throw error }
                    options.periods = count
                case "PRODUCTION":
                    let list: [Double]
                    if args.count == 1, let source = try find(args[0], in: sheet) {
                        list = try values(source)
                    } else {
                        list = try args.map {
                            guard let amount = try scalarArgument($0, sheet: sheet) else { throw error }
                            return amount
                        }
                    }
                    guard !list.isEmpty else { throw error }
                    options.production = try list.map {
                        guard let amount = Int(exactly: $0) else { throw error }
                        return amount
                    }
                case "WLENGTH": options.warrantyLength = try scalar()
                case "COST": options.unitCost = try scalar()
                case "CONFIDENCE": options.confidence = try confidence(scalar())
                default: throw error
                }
            }
        }
        guard seen.intersection(methods).count <= 1, seen.intersection(sides).count <= 1 else {
            throw SigmaError.invalid("Для WPREDICTIONS выберите один способ оценки и один вид доверительного интервала.")
        }
        if seen.contains("LSXY") { options.method = .leastSquares }
        if seen.contains("LOWCI") { options.confidenceSide = .lower }
        if seen.contains("UPCI") { options.confidenceSide = .upper }
        if seen.contains("GPFPLOT") || seen.contains("GPCPLOT") {
            options.plotFailures = seen.contains("GPFPLOT")
            options.plotCost = seen.contains("GPCPLOT")
        }
        options.plotConfidence = seen.contains("GCI")
        guard options.unitCost != nil || seen.isDisjoint(with: ["GPCPLOT", "SPCOST", "SCLCOST"]) else {
            throw SigmaError.invalid("Для графика и сохранения затрат укажите COST.")
        }
        let result = try WarrantyPrediction.run(.init(lower: start, upper: end, frequency: frequency), options: options,
                                                cancellation: cancellation)
        var columns: [Column] = [], destinations: [Token] = []
        for (name, targets) in output {
            let estimates = name.hasSuffix("COST") ? result.forecast.compactMap(\.cost) : result.forecast.map(\.failures)
            let bounds = name.hasPrefix("SCL")
            let values: [[Double?]] = if !bounds { [estimates.map { $0.value }] }
                else if targets.count == 2 { [estimates.map(\.lower), estimates.map(\.upper)] }
                else if options.confidenceSide == .lower { [estimates.map(\.lower)] }
                else if options.confidenceSide == .upper { [estimates.map(\.upper)] }
                else { [] }
            guard targets.count == values.count else {
                throw SigmaError.invalid("Проверьте число выходных столбцов \(name).")
            }
            columns += values.map {
                Column(id: "", name: name, kind: .numeric, values: $0.map { $0.map(Cell.number) ?? .missing })
            }
            destinations += targets
        }
        return (result, columns.isEmpty ? nil : try store(columns, in: &sheet, at: destinations[...]).last)
    }

    private static func warrantyData(_ command: Command, sheet: inout Worksheet) throws -> String? {
        var seen: Set<String> = []
        var destinations: [Token] = []
        let keys = ["SHPROW", "STWDATA", "AFTER"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для TWARRANTY.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            if key == "STWDATA" {
                destinations = try expandColumns(args)
                guard destinations.count == 3, !seen.contains("AFTER") else { throw error }
            } else {
                guard args.isEmpty, key != "AFTER" || destinations.isEmpty else { throw error }
            }
        }
        let columns = try expandColumns(Array(command.main.tokens.dropFirst())).map { try column($0, in: sheet) }
        let data = try IntervalReliability.warranty(columns, shipmentsInFirstRow: seen.contains("SHPROW"))
        let output = [data.lower, data.upper] + [data.frequency].compactMap { $0 }
        if destinations.isEmpty {
            try sheet.storeAnalysisColumns(output)
            return sheet.columns.last?.id
        }
        return try store(output, in: &sheet, at: destinations[...]).last
    }

    private static func intervalDistributionRequest(_ command: Command, sheet: Worksheet, overview: Bool)
        throws -> (inputs: [IntervalReliability.Input], group: Column?, options: ReliabilityDistributionID.Options,
                   warrantyStorage: [Column]?, mode: ReliabilityDistributionOverview.Mode?) {
        let tokens = try expandColumns(Array(command.main.tokens.dropFirst()))
        var special: Set<String> = [], clauses: [SessionSyntax.Line] = []
        var nonparametric: ReliabilityDistributionOverview.Mode?
        let models = ReliabilityDistributionID.models.map(\.rawValue)
        var explicitModels = 0
        let regular = ["FREQUENCY", "BY", "PTILES", "MLE", "LSXY", "TITLE", "SEPARATE", "XMINIMUM", "XMAXIMUM",
                       "XLABEL", "CONFIDENCE", "LOWCI", "UPCI", "TWOCI"]
            + models
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let key = clause.verb
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(key) для \(command.main.verb).")
            if overview, ["TURNBULL", "TURN", "ACTUARIAL", "ACTURIAL", "ACTU"].contains(key) {
                guard clause.tokens.count == 1, !clause.tokens[0].quoted, nonparametric == nil else { throw error }
                nonparametric = key.hasPrefix("TURN") ? .turnbull : .intervalActuarial
            } else if let word = ["WDATA", "SHPROW", "STWDATA"].first(where: { $0 == key || $0.prefix(4) == key }) {
                guard clause.tokens.count == 1, !clause.tokens[0].quoted, special.insert(word).inserted else { throw error }
            } else {
                guard regular.contains(where: { $0 == key || $0.prefix(4) == key }) else { throw error }
                if models.contains(where: { $0 == key || $0.prefix(4) == key }) { explicitModels += 1 }
                clauses.append(clause)
            }
        }
        let warranty = special.contains("WDATA")
        guard !tokens.isEmpty, warranty || (special.isEmpty && tokens.count <= 100 && tokens.count.isMultiple(of: 2)) else {
            throw SigmaError.invalid("Укажите столбцы начала и конца или данные WDATA.")
        }
        if warranty, clauses.contains(where: { ["BY", "FREQ"].contains(String($0.verb.prefix(4))) }) {
            throw SigmaError.invalid("BY и FREQUENCY доступны для столбцов интервалов.")
        }
        let starts = warranty ? tokens.prefix(1) : tokens.prefix(tokens.count / 2)
        let main = SessionSyntax.Line(number: command.main.number, tokens: [command.main.tokens[0]] + starts, ending: command.main.ending)
        let shared = try reliabilityDistributionRequest(Command(main: main, subcommands: clauses), sheet: sheet, overview: false)
        var options = shared.options
        let mode: ReliabilityDistributionOverview.Mode?
        if overview {
            guard explicitModels <= 1, nonparametric == nil || (explicitModels == 0 && options.method == .likelihood) else {
                throw SigmaError.invalid("Выберите одно распределение или один непараметрический метод.")
            }
            mode = nonparametric ?? .parametric(options.models.first ?? .weibull)
        } else { mode = nil }
        options.percentiles = Set([1.0, 5, 10, 50] + options.percentiles).sorted()
        if warranty {
            let converted = try IntervalReliability.warranty(tokens.map { try column($0, in: sheet) },
                                                               shipmentsInFirstRow: special.contains("SHPROW"))
            let columns = [converted.lower, converted.upper] + [converted.frequency].compactMap { $0 }
            return ([converted], nil, options, special.contains("STWDATA") ? columns : nil, mode)
        }
        let upper = try tokens.dropFirst(starts.count).map { try column($0, in: sheet) }
        let inputs = zip(shared.inputs, upper).map { IntervalReliability.Input(lower: $0.time, upper: $1, frequency: $0.frequency) }
        return (inputs, shared.group, options, nil, mode)
    }

    private static func reliabilityDistributionRequest(_ command: Command, sheet: Worksheet, overview: Bool)
        throws -> (inputs: [ReliabilityDistributionID.Input], group: Column?, options: ReliabilityDistributionID.Options,
                   mode: ReliabilityDistributionOverview.Mode?) {
        typealias Analysis = ReliabilityDistributionID
        typealias Overview = ReliabilityDistributionOverview
        let samples = try expandColumns(Array(command.main.tokens.dropFirst())).map { try column($0, in: sheet) }
        var options = Analysis.Options()
        var models: [Analysis.Model] = [], frequencies: [Column] = [], indicators: [Column] = []
        var values: [Cell] = [], stops: [Double] = [], scheme: String?
        var group: Column?
        var lifeIntervals: Overview.Intervals?
        var seen: Set<String> = []
        let schemes = ["CENSOR", "UPTIME", "UPFAIL"]
        let methods = ["MLE", "LSXY"]
        let positions = Analysis.Position.allCases.map(\.command)
        let ties = ["ALLPTS", "AVEPTS", "MAXPTS"]
        let intervals = ["LOWCI", "UPCI", "TWOCI"]
        let parameters = ["FREQUENCY", "BY", "CVALUE", "PTILES", "TITLE", "SEPARATE", "XMINIMUM", "XMAXIMUM",
                          "XLABEL", "CONFIDENCE"]
        let overviewWords = overview ? ["KMESTIMATE", "INTBY", "INTENDPOINTS", "ACTUARIAL"] : []
        let words = [parameters, schemes, methods, positions, ties, intervals,
                     overviewWords, Analysis.models.map(\.rawValue)].flatMap { $0 }
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(command.main.verb).")
            let aliases = ["ALLPT": "ALLPTS", "AVEPT": "AVEPTS", "MAXPT": "MAXPTS",
                           "EXPO": "EXPONENTIAL", "KMESTIMATES": "KMESTIMATE"]
            let key = aliases[clause.verb] ?? clause.verb
            guard !clause.tokens[0].quoted,
                  let word = words.first(where: { $0 == key || $0.prefix(4) == key }),
                  seen.insert(word).inserted else { throw error }
            func checkExclusive(_ alternatives: [String]) throws {
                guard alternatives.filter(seen.contains).count == 1 else { throw error }
            }
            func numbers() throws -> [Double] {
                guard !args.isEmpty, args.allSatisfy({ !$0.quoted }) else { throw error }
                return try ToleranceSampleSize.expandList(args.map(\.value)) {
                    guard let v = try scalarArgument(Token(value: $0), sheet: sheet) else { throw error }
                    return v
                }
            }
            switch word {
            case "FREQUENCY", "CENSOR":
                let columns = try expandColumns(args).map { try column($0, in: sheet) }
                guard !columns.isEmpty, columns.count == 1 || columns.count == samples.count else { throw error }
                if word == "FREQUENCY" { frequencies = columns }
                else { try checkExclusive(schemes); scheme = word; indicators = columns }
            case "BY":
                guard args.count == 1 else { throw error }
                group = try column(args[0], in: sheet)
            case "CVALUE":
                guard !args.isEmpty, args.count == 1 || args.count == samples.count else { throw error }
                values = try args.map {
                    if !$0.quoted, let value = try scalarArgument($0, sheet: sheet) { return .number(value) }
                    return .text($0.value)
                }
            case "UPTIME", "UPFAIL":
                try checkExclusive(schemes)
                scheme = word
                stops = try numbers()
                guard stops.count == 1 || stops.count == samples.count else { throw error }
            case "PTILES": options.percentiles = try numbers()
            case "INTBY":
                let values = try numbers()
                guard lifeIntervals == nil, values.count == 2 else { throw error }
                lifeIntervals = .regular(end: values[0], step: values[1])
            case "INTENDPOINTS":
                guard lifeIntervals == nil else { throw error }
                if args.count == 1, let edgeColumn = try find(args[0], in: sheet) {
                    let values = edgeColumn.sampleNumbers.compactMap { $0 }
                    guard edgeColumn.kind == .numeric, values.count == edgeColumn.sampleNumbers.count else { throw error }
                    lifeIntervals = .endpoints(values)
                } else { lifeIntervals = .endpoints(try numbers()) }
            case "KMESTIMATE", "ACTUARIAL":
                guard args.isEmpty else { throw error }
            case "XMINIMUM", "XMAXIMUM", "CONFIDENCE":
                let values = try numbers()
                guard values.count == 1 else { throw error }
                if word == "XMINIMUM" { options.xMinimum = values[0] }
                else if word == "XMAXIMUM" { options.xMaximum = values[0] }
                else { options.confidence = values[0] / 100 }
            case "TITLE", "XLABEL":
                guard args.count == 1, args[0].quoted else { throw error }
                if word == "TITLE" { options.title = args[0].value }
                else { options.xLabel = args[0].value }
            default:
                guard args.isEmpty else { throw error }
                if methods.contains(word) {
                    try checkExclusive(methods)
                    options.method = word == "LSXY" ? .leastSquares : .likelihood
                } else if let index = positions.firstIndex(of: word) {
                    try checkExclusive(positions)
                    options.position = Analysis.Position.allCases[index]
                } else if let index = ties.firstIndex(of: word) {
                    try checkExclusive(ties)
                    options.ties = Analysis.Ties.allCases[index]
                } else if let index = intervals.firstIndex(of: word) {
                    try checkExclusive(intervals)
                    options.confidenceSide = [Analysis.ConfidenceSide.lower, .upper, .twoSided][index]
                } else if word == "SEPARATE" { options.separate = true }
                else if let model = Analysis.Model(rawValue: word) { models.append(model) }
                else { throw error }
            }
        }
        guard values.isEmpty || scheme == "CENSOR" else {
            throw SigmaError.invalid("CVALUE требует столбец CENSOR.")
        }
        if !models.isEmpty { options.models = models }
        let mode: Overview.Mode?
        if overview {
            let km = seen.contains("KMESTIMATE"), actuarial = seen.contains("ACTUARIAL") || lifeIntervals != nil
            guard models.count <= 1, !(km && actuarial), models.isEmpty || (!km && !actuarial) else {
                throw SigmaError.invalid("Выберите один метод обзора или одно распределение.")
            }
            if km { mode = .kaplanMeier }
            else if let lifeIntervals { mode = .actuarial(lifeIntervals) }
            else if actuarial { throw SigmaError.invalid("Для ACTUARIAL укажите интервалы через INTBY или INTENDPOINTS.") }
            else { mode = .parametric(models.first ?? .weibull) }
        } else { mode = nil }
        func selected<T>(_ list: [T], index: Int) -> T? {
            list.isEmpty ? nil : list[list.count == 1 ? 0 : index]
        }
        let inputs: [Analysis.Input] = try samples.enumerated().map { index, sample in
            let censoring: Analysis.Censoring
            if let indicator = selected(indicators, index: index) {
                censoring = .indicator(indicator, value: selected(values, index: index))
            } else if let stop = selected(stops, index: index) {
                if scheme == "UPTIME" { censoring = .time(stop) }
                else {
                    guard let rank = Int(exactly: stop) else { throw SigmaError.invalid("UPFAIL требует целый номер отказа.") }
                    censoring = .failureRank(rank)
                }
            } else { censoring = .none }
            return .init(time: sample, frequency: selected(frequencies, index: index), censoring: censoring)
        }
        return (inputs, group, options, mode)
    }

    private static func distributionIdentification(_ command: Command, sheet: inout Worksheet,
                                                   cancellation: () throws -> Void)
        throws -> (DistributionIdentification.Result, String?) {
        typealias Model = DistributionIdentification.Model
        let main = Array(command.main.tokens.dropFirst())
        guard main.count <= 2 else { throw SigmaError.invalid("Укажите столбец измерений и, при необходимости, подгруппы.") }
        var input = Array(main.prefix(1))
        var grouping = NormalCapability.Grouping.size(1)
        if main.count == 2 {
            if let raw = try scalarArgument(main[1], sheet: sheet) {
                guard let size = Int(exactly: raw), size > 0 else {
                    throw SigmaError.invalid("Укажите положительный целый размер подгруппы.")
                }
                grouping = .size(size)
            } else {
                grouping = .identifiers(try column(main[1], in: sheet))
            }
        }
        let tables: Set<String> = ["RDESCRIPTIVE", "RFITTESTS", "RESTIMATE", "RPTILE"]
        let keys = ["RSUB", "ALL", "SPVALUE", "CONFIDENCE", "SEPARATE", "NOCI", "STORE"] + tables.sorted() + Model.allCases.map(\.rawValue)
        var options = DistributionIdentification.Options()
        var selected = Set<Model>(), used = Set<String>(), transform: Model?
        var storage: [Model: [Token]] = [:], significance: [Token] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для DCAPA.")
            let args = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb }) ?? keys.first(where: { $0.prefix(4) == clause.verb })
            else { throw error }
            if key == "STORE" {
                guard let transform, storage[transform] == nil, !args.isEmpty else { throw error }
                storage[transform] = try expandColumns(args)
                continue
            }
            guard used.insert(key).inserted else { throw error }
            transform = nil
            if let model = Model(rawValue: key) {
                selected.insert(model)
                if model.isTransformation {
                    transform = model
                    guard args.count <= 1 else { throw error }
                    if let token = args.first {
                        guard let value = try scalarArgument(token, sheet: sheet) else { throw error }
                        if model == .boxCox { options.lambda = value }
                        else { options.johnsonCriterion = value }
                    }
                } else if !args.isEmpty { throw error }
                continue
            }
            switch key {
            case "RSUB":
                guard main.isEmpty, !args.isEmpty else { throw error }
                input = try expandColumns(args)
                grouping = .acrossRows
            case "SPVALUE":
                significance = try expandColumns(args)
                guard significance.count == 3 else { throw error }
            case "RPTILE":
                options.percentiles = args.isEmpty ? DistributionIdentification.defaultPercentiles
                    : try capabilityValues(args, sheet: sheet, missing: false).compactMap { $0 }
            case "CONFIDENCE":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                options.confidence = value / 100
            default:
                guard args.isEmpty else { throw error }
            }
        }
        guard !input.isEmpty, storage.values.allSatisfy({ $0.count == input.count }) else {
            throw SigmaError.invalid("Для STORE укажите один выходной столбец на каждый столбец измерений.")
        }
        if used.contains("ALL") { selected.formUnion(Model.allCases.filter { !$0.isTransformation }) }
        if !selected.isEmpty { options.models = Model.allCases.filter(selected.contains) }
        options.separate = used.contains("SEPARATE")
        options.showIntervals = !used.contains("NOCI")
        if !used.isDisjoint(with: tables) {
            options.descriptive = used.contains("RDESCRIPTIVE")
            options.fitTests = used.contains("RFITTESTS")
            options.estimates = used.contains("RESTIMATE")
        }
        let columns = try input.map { try column($0, in: sheet) }
        let result = try DistributionIdentification.fit(columns, grouping: grouping, options: options, cancellation: cancellation)
        var output: [Column] = [], tokens: [Token] = []
        for model in [Model.boxCox, .johnson] {
            guard let assigned = storage[model] else { continue }
            let transformed = try result.transformed(model, from: columns)
            guard !transformed.isEmpty else { continue }
            output += transformed
            tokens += assigned
        }
        if !significance.isEmpty {
            output += result.significanceColumns
            tokens += significance
        }
        guard !output.isEmpty else { return (result, nil) }
        let ids = try tokens.map { try destination($0, in: &sheet) }
        let length = output.map(\.dataRowCount).max() ?? 0
        for index in output.indices {
            output[index].storedRowCount = output[index].values.count
            output[index].values += Array(repeating: .missing, count: length - output[index].values.count)
        }
        try sheet.storeAnalysisColumns(output, replacing: ids)
        return (result, ids.last)
    }

    private static func johnson(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (JohnsonTransformation.Result, String?) {
        let main = Array(command.main.tokens.dropFirst())
        guard main.count <= 1 else { throw SigmaError.invalid("Укажите один столбец или подкоманду RSUB.") }
        var input = main, storage: [Token] = [], parameters: Token?
        var criterion = JohnsonTransformation.defaultCriterion
        var used = Set<String>()
        let keys = ["RSUB", "STORE", "SPARAMETERS", "PVALUE"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для JOHNSON.")
            let args = Array(clause.tokens.dropFirst())
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            switch key {
            case "RSUB":
                guard main.isEmpty, !args.isEmpty else { throw error }
                input = try expandColumns(args)
            case "STORE":
                guard !args.isEmpty else { throw error }
                storage = try expandColumns(args)
            case "SPARAMETERS":
                guard args.count <= 1 else { throw error }
                parameters = args.first
            default:
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                criterion = value
            }
        }
        guard !input.isEmpty, storage.isEmpty || storage.count == input.count else {
            throw SigmaError.invalid("Укажите столбцы измерений и один столбец вывода на каждый входной столбец.")
        }
        let columns = try input.map { try column($0, in: sheet) }
        let result = try JohnsonTransformation.fit(columns, criterion: criterion, cancellation: cancellation)
        var destinations = sheet
        var ids = try (storage + [parameters].compactMap { $0 }).map { try destination($0, in: &destinations) }
        guard Set(ids).count == ids.count else { throw SigmaError.invalid("Укажите разные столбцы для результатов Джонсона.") }
        let saveParameters = used.contains("SPARAMETERS")
        guard let best = result.best, !ids.isEmpty || saveParameters else { return (result, nil) }
        var output = storage.isEmpty ? [] : try result.columns(from: columns)
        if saveParameters {
            let estimates = best.parameterColumn
            if parameters == nil {
                try destinations.addColumn(name: estimates.name, kind: estimates.kind)
                if let id = destinations.columns.last?.id { ids.append(id) }
            }
            output.append(estimates)
        }
        let length = output.map(\.dataRowCount).max() ?? 0
        for index in output.indices {
            output[index].storedRowCount = output[index].values.count
            output[index].values += Array(repeating: .missing, count: length - output[index].values.count)
        }
        try destinations.storeAnalysisColumns(output, replacing: ids)
        sheet = destinations
        return (result, ids.last)
    }

    private static func capabilityValues(_ args: [Token], sheet: Worksheet, missing: Bool) throws -> [Double?] {
        let error = SigmaError.invalid("Укажите числовые константы или один числовой столбец параметров.")
        let values: [Double?]
        if args.count == 1, let column = try find(args[0], in: sheet) {
            guard column.kind == .numeric else { throw error }
            values = column.sampleNumbers
        } else {
            values = try args.map { token in
                if missing, !token.quoted, token.value == "*" { return nil }
                if let value = try scalarArgument(token, sheet: sheet) { return value }
                throw error
            }
        }
        guard !values.isEmpty, missing || values.allSatisfy({ $0 != nil }) else { throw error }
        return values
    }

    private static func boxCoxTimeSeries(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (reports: [AnalysisRun], column: String?) {
        guard command.main.tokens.count == 2 else { throw SigmaError.invalid("Для TBOXCOX укажите один числовой ряд.") }
        let source = sheet
        let series = try column(command.main.tokens[1], in: source)
        var options = TimeSeriesBoxCox.Options(showMethod: false, showPlots: false)
        var stamp: Column?, storage: Token?
        var used = Set<String>()
        let keys = ["PERIOD", "LULIMITS", "LAMBDA", "TMETHOD", "GTSPLOT", "STORE"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для TBOXCOX.")
            guard !clause.tokens[0].quoted,
                  let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            let args = clause.tokens.dropFirst()
            switch key {
            case "PERIOD":
                guard args.count == 1, let token = args.first else { throw error }
                options.period = try seriesInteger(token, sheet: source)
            case "LULIMITS":
                guard !used.contains("LAMBDA"), args.count == 2,
                      let low = try scalarArgument(args[args.startIndex], sheet: source),
                      let high = try scalarArgument(args[args.startIndex + 1], sheet: source) else { throw error }
                options.mode = .automatic(lower: low, upper: high)
            case "LAMBDA":
                guard !used.contains("LULIMITS"), args.count == 1, let token = args.first,
                      let value = try scalarArgument(token, sheet: source) else { throw error }
                options.mode = .fixed(value)
            case "TMETHOD":
                guard args.isEmpty else { throw error }
                options.showMethod = true
            case "GTSPLOT":
                guard args.count <= 1 else { throw error }
                stamp = try args.first.map { try column($0, in: source) }
                options.showPlots = true
            case "STORE":
                guard args.count == 1 else { throw error }
                storage = args.first
            default: throw error
            }
        }
        let result = try TimeSeriesBoxCox.fit(series, options: options, stamp: stamp, cancellation: cancellation)
        var saved: String?
        if let storage {
            if let transformed = result.transformed {
                saved = try store([transformed], in: &sheet, at: [storage][...]).first
            } else {
                var destinationPreview = source
                _ = try destination(storage, in: &destinationPreview)
            }
        }
        let reports = options.showMethod || options.showPlots ? [result.report(in: source)] : []
        return (reports, saved)
    }

    private static func arima(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        var fields = command.main.tokens.dropFirst()
        var orders: [Int] = []
        while let first = fields.first, let number = try scalarArgument(first, sheet: source) {
            guard let value = Int(exactly: number), orders.count < 7 else {
                throw SigmaError.invalid("Укажите целые порядки ARIMA.")
            }
            orders.append(value)
            fields = fields.dropFirst()
        }
        let columns = try expandColumns(Array(fields))
        guard (orders.count == 3 || orders.count == 7), (1...4).contains(columns.count) else {
            throw SigmaError.invalid("Для ARIMA укажите p d q, при сезонности P D Q и период, затем исходный столбец и до трёх выходных.")
        }
        var model = ARIMA.Orders(ar: orders[0], difference: orders[1], ma: orders[2])
        if orders.count == 7 {
            model.seasonalAR = orders[3]
            model.seasonalDifference = orders[4]
            model.seasonalMA = orders[5]
            model.period = orders[6]
        }
        var options = ARIMA.Options(orders: model)
        let series = try column(columns[0], in: source)
        var writes = Array(zip([ARIMA.Output.residuals, .fits, .coefficients], columns.dropFirst()))
        var seen = Set<String>()
        var plots = Set<MovingAverage.ResidualPlot>()
        var variables: [Column] = []
        var brief = 2
        let flags = ["CONSTANT", "NOCONSTANT", "GSERIES", "GACF", "GPACF", "GFOURPACK"] + MovingAverage.ResidualPlot.allCases.map(\.rawValue)
        let keywords = flags + ["FORECAST", "STARTING", "GVARIABLE", "BRIEF"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ARIMA.")
            guard !clause.tokens[0].quoted,
                  let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb })
                ?? (clause.verb == "FORECASTS" ? "FORECAST" : nil), seen.insert(key).inserted else { throw error }
            let arguments = clause.tokens.dropFirst()
            if flags.contains(key) && !arguments.isEmpty { throw error }
            if let plot = MovingAverage.ResidualPlot(rawValue: key) {
                plots.insert(plot)
                continue
            }
            switch key {
            case "CONSTANT", "NOCONSTANT":
                guard options.constant == nil else { throw error }
                options.constant = key == "CONSTANT"
            case "GSERIES": options.showPlot = true
            case "GACF": options.showACF = true
            case "GPACF": options.showPACF = true
            case "GFOURPACK": plots.formUnion(MovingAverage.ResidualPlot.allCases)
            case "GVARIABLE":
                variables = try expandColumns(Array(arguments)).map { try column($0, in: source) }
                guard !variables.isEmpty, Set(variables.map(\.id)).count == variables.count else { throw error }
            case "STARTING":
                guard arguments.count == 1, let token = arguments.first else { throw error }
                let start = try column(token, in: source)
                let values = start.sampleNumbers.compactMap { $0 }
                guard start.kind == .numeric, values.count == start.sampleNumbers.count else { throw error }
                options.starting = values
            case "BRIEF":
                guard arguments.count == 1, let token = arguments.first else { throw error }
                brief = try seriesInteger(token, sheet: source)
                guard (0...4).contains(brief) else { throw error }
            case "FORECAST":
                var rest = arguments
                guard let first = rest.popFirst() else { throw error }
                options.horizon = try seriesInteger(first, sheet: source)
                if let second = rest.first, try scalarArgument(second, sheet: source) != nil {
                    options.origin = options.horizon
                    options.horizon = try seriesInteger(second, sheet: source)
                    rest = rest.dropFirst()
                }
                let destinations = try expandColumns(Array(rest))
                guard [0, 1, 3].contains(destinations.count), (1...150).contains(options.horizon) else { throw error }
                writes += zip([ARIMA.Output.forecast, .lower, .upper], destinations)
            default: throw error
            }
        }
        options.brief = max(1, brief)
        let result = try ARIMA.fit(series, options: options, residualPlots: plots, residualVariables: variables,
                                   cancellation: cancellation)
        guard brief != 0 else { return ([], nil) }
        let rows = writes.map { item in
            item.0.needsForecast ? result.forecasts.count : (item.0 == .coefficients ? result.coefficients.count : result.actual.count)
        }.max()
        let ids = try writes.isEmpty ? [] : store(writes.map { result.output($0.0, rows: rows) }, in: &sheet, at: writes.map(\.1)[...])
        return ([result.report(in: source)], ids.last)
    }

    private static func automaticARIMA(_ command: Command, sheet: inout Worksheet, models: [AnalysisRun],
                                       cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        typealias Search = AutomaticARIMA
        let source = sheet
        guard command.main.tokens.count == 2 else { throw SigmaError.invalid("Укажите один временной ряд для ATARIMA.") }
        let series = try column(command.main.tokens[1], in: source)
        var options = Search.Options()
        var plots = Set<MovingAverage.ResidualPlot>(), tables = Set<Search.Table>(), variables: [Column] = []
        let outputKeys = Search.Output.allCases.filter { $0 != .upper && $0 != .originalUpper }.map(\.rawValue)
        let flags = ["CONSTANT", "AICC", "AIC", "BIC", "GACF", "GPACF", "GFOURPACK", "NODEFAULT", "SMODEL"]
            + MovingAverage.ResidualPlot.allCases.map(\.rawValue) + Search.Table.allCases.map(\.rawValue)
        let keywords = flags + ["BMODEL", "SEASON", "FORECAST", "CONFIDENCE", "BOXCOX", "LULIMITS", "GTSERIES", "GVARIABLE", "RTYPE"]
            + outputKeys
        var seen = Set<String>(), writes: [(Search.Output, Token)] = []
        var lambdaLimits: (Double, Double)?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ATARIMA.")
            guard !clause.tokens[0].quoted,
                  let key = keywords.first(where: { $0 == clause.verb })
                    ?? keywords.first(where: { $0.prefix(4) == clause.verb }), seen.insert(key).inserted else { throw error }
            let arguments = Array(clause.tokens.dropFirst())
            if flags.contains(key) && !arguments.isEmpty { throw error }
            if let plot = MovingAverage.ResidualPlot(rawValue: key) { plots.insert(plot); continue }
            if let table = Search.Table(rawValue: key) { tables.insert(table); continue }
            if let criterion = Search.Criterion(rawValue: key) {
                guard seen.intersection(Search.Criterion.allCases.map(\.rawValue)).count == 1 else { throw error }
                options.criterion = criterion
                continue
            }
            if let output = Search.Output(rawValue: key) {
                let destinations = try expandColumns(arguments)
                let pair = output == .lower || output == .originalLower
                guard destinations.count == (pair ? 2 : 1) else { throw error }
                writes.append((output, destinations[0]))
                if pair { writes.append((output == .lower ? .upper : .originalUpper, destinations[1])) }
                continue
            }
            switch key {
            case "CONSTANT": options.constant = true
            case "GACF": options.showACF = true
            case "GPACF": options.showPACF = true
            case "GFOURPACK": plots.formUnion(MovingAverage.ResidualPlot.allCases)
            case "SMODEL": options.storeModel = true
            case "NODEFAULT": break
            case "GTSERIES":
                guard arguments.count <= 1 else { throw error }
                options.showPlot = true
                if let stamp = arguments.first {
                    let column = try column(stamp, in: source)
                    options.timeAxis = .init(scale: .stamps([column]))
                }
            case "GVARIABLE":
                variables = try expandColumns(arguments).map { try column($0, in: source) }
                guard !variables.isEmpty, Set(variables.map(\.id)).count == variables.count else { throw error }
            case "BMODEL", "SEASON":
                guard arguments.count == (key == "SEASON" ? 6 : 5) else { throw error }
                let values = try arguments.map { try seriesInteger($0, sheet: source) }
                if key == "BMODEL" {
                    options.difference = values[0]
                    options.ar = .init(values[1], values[2])
                    options.ma = .init(values[3], values[4])
                } else {
                    options.season = .init(period: values[0], difference: values[1], ar: .init(values[2], values[3]), ma: .init(values[4], values[5]))
                }
            case "FORECAST":
                guard (1...2).contains(arguments.count), let last = arguments.last else { throw error }
                options.horizon = try seriesInteger(last, sheet: source)
                guard (1...150).contains(options.horizon) else { throw error }
                if arguments.count == 2 { options.origin = try seriesInteger(arguments[0], sheet: source) }
            case "CONFIDENCE":
                guard arguments.count == 1, let value = try scalarArgument(arguments[0], sheet: source) else { throw error }
                options.confidence = value / 100
            case "BOXCOX":
                guard arguments.count <= 1 else { throw error }
                if let token = arguments.first {
                    guard let value = try scalarArgument(token, sheet: source) else { throw error }
                    options.transformation = .fixed(value)
                } else { options.transformation = .optimal(lower: -1, upper: 2) }
            case "LULIMITS":
                guard arguments.count == 2, let low = try scalarArgument(arguments[0], sheet: source),
                      let high = try scalarArgument(arguments[1], sheet: source) else { throw error }
                lambdaLimits = (low, high)
            case "RTYPE":
                guard arguments.count == 1, let value = try scalarArgument(arguments[0], sheet: source), value == 1 || value == 2 else {
                    throw error
                }
                options.standardizedResiduals = value == 2
            default: throw error
            }
        }
        if let (low, high) = lambdaLimits {
            guard case .optimal = options.transformation else { throw SigmaError.invalid("LULIMITS требует автоматического выбора λ.") }
            options.transformation = .optimal(lower: low, upper: high)
        }
        options.tables = seen.contains("NODEFAULT") ? tables : Search.Table.defaults.union(tables)
        guard (!seen.contains("CONFIDENCE") || options.horizon > 0), writes.allSatisfy({
            (!$0.0.needsForecast || options.horizon > 0) && (!$0.0.needsTransformation || options.transformation != nil)
        }) else { throw SigmaError.invalid("Для выбранных выходных столбцов требуется прогноз или преобразование Бокса — Кокса.") }
        var result = try Search.search(series, options: options, residualPlots: plots, residualVariables: variables,
                                       cancellation: cancellation)
        if options.storeModel {
            let high = models.compactMap { $0.automaticARIMA?.objectID }.max() ?? 0
            guard high < Int.max else { throw Statistics.rangeError }
            result.selection.objectID = high + 1
        }
        let ids = try storeAutomaticARIMA(writes, result: &result, sheet: &sheet)
        return ([result.report(in: source)], ids.last)
    }

    private static func storeAutomaticARIMA(_ writes: [(AutomaticARIMA.Output, Token)], result: inout AutomaticARIMA.Outcome,
                                            sheet: inout Worksheet) throws -> [String] {
        guard !writes.isEmpty else { return [] }
        let outputs = writes.map { result.output($0.0) }
        let rows = outputs.map(\.values.count).max() ?? 0
        let ids = try store(writes.map { result.output($0.0, rows: rows) }, in: &sheet, at: writes.map(\.1)[...])
        result.selection.destinations = zip(writes, ids).map { pair, id in
            .init(output: pair.0, name: sheet.columns.first(where: { $0.id == id })?.name ?? id)
        }
        return ids
    }

    private static func multipleLags(_ command: Command, source: Worksheet, cancellation: () throws -> Void)
        throws -> (columns: [Column], newSheet: Bool, report: AnalysisRun?) {
        guard command.main.tokens.count == 1 else {
            throw SigmaError.invalid("В MLAG укажите исходные столбцы через ROOT.")
        }
        var pending: Column?
        var groups: [(Column, [Int])] = []
        var newSheet: Bool?
        var includeSource = false, showMethod = false
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для MLAG.")
            guard !clause.tokens[0].quoted, pending == nil || clause.verb == "LAGS" else { throw error }
            let args = Array(clause.tokens.dropFirst())
            switch clause.verb {
            case "ROOT":
                guard args.count == 1 else { throw error }
                pending = try column(args[0], in: source)
            case "LAGS":
                guard let root = pending, args.allSatisfy({ !$0.quoted }), !groups.contains(where: { $0.0.id == root.id }) else { throw error }
                let counts = try SeriesTransforms.lagCounts(args.map(\.value), for: root) { text in
                    try scalarArgument(Token(value: text), sheet: source).flatMap(Int.init(exactly:))
                }
                groups.append((root, counts))
                pending = nil
            case "AFTER", "NWORKSHEET", "NWOR":
                guard args.isEmpty, newSheet == nil else { throw error }
                newSheet = clause.verb != "AFTER"
            case "INROOT", "INRO":
                guard args.isEmpty, newSheet == true, !includeSource else { throw error }
                includeSource = true
            case "TMETHOD", "TMET":
                guard args.isEmpty, !showMethod else { throw error }
                showMethod = true
            default: throw error
            }
        }
        guard pending == nil, let newSheet, !groups.isEmpty else {
            throw SigmaError.invalid("Для MLAG укажите ROOT с LAGS и место записи AFTER или NWORKSHEET.")
        }
        let columns = try SeriesTransforms.lagColumns(groups, includeSource: includeSource,
                                                       existingColumns: newSheet ? 0 : source.columns.count, cancellation: cancellation)
        let report = showMethod ? AnalysisRun(title: "Лаги", worksheet: source.name, worksheetID: source.id,
                                              worksheetRevision: source.dataRevision, inputs: groups.map { $0.0.name },
                                              parameters: groups.map { column, counts in
                                                  "\(column.name) — \(counts.map(String.init).joined(separator: ", "))"
                                              }, metrics: []) : nil
        return (columns, newSheet, report)
    }

    private static func smoothSeries(_ command: Command, method: Verb, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet, inputs = Array(command.main.tokens.dropFirst())
        let movingAverage = method == .movingAverage
        let double = method == .doubleExponential
        let winters = method == .holtWinters
        let lengthRequired = movingAverage || winters
        guard inputs.count == (lengthRequired ? 2 : 1) else {
            let argument = winters ? " и длину сезона" : (movingAverage ? " и длину окна" : "")
            throw SigmaError.invalid("Для \(method.rawValue) укажите числовой ряд\(argument).")
        }
        let series = try column(inputs[0], in: source)
        let length = try lengthRequired ? seriesInteger(inputs[1], sheet: source) : nil
        let titleDefaults: [Verb: String] = [.singleExponential: SingleExponential.title,
                                              .doubleExponential: DoubleExponential.title, .holtWinters: HoltWinters.title]
        var title = titleDefaults[method] ?? "Скользящее среднее"
        var centered = false, plotSmoothed = false, showPlot = true
        var horizon = 0, first = 1
        var seasonalModel = SeasonalDecomposition.Model.multiplicative
        var origin: Int?, weight: Double?, initial: Double?
        var weights: DoubleExponential.Weights?
        var winterWeights = HoltWinters.Weights()
        let plotKeys = MovingAverage.ResidualPlot.allCases.map(\.rawValue)
        let flags = ["SMPLOT", "NOPLOT", "GFOURPACK"] + plotKeys + (movingAverage ? ["CENTER"] : [])
            + (winters ? ["ADDITIVE"] : [])
        let extras: [String]
        switch method {
        case .doubleExponential: extras = ["WEIGHTS"]
        case .holtWinters: extras = ["WEIGHTS", "FIRST"]
        case .singleExponential: extras = ["WEIGHT", "INITIAL"]
        default: extras = []
        }
        let singles = ["FORECASTS", "ORIGIN", "BRIEF", "TITLE"] + extras
        var outputKeys = MovingAverage.Output.allCases.map(\.rawValue)
        if double { outputKeys += DoubleExponential.Component.allCases.map(\.rawValue) }
        if winters { outputKeys += HoltWinters.Component.allCases.map(\.rawValue) }
        let keywords = flags + singles + outputKeys + ["GVARIABLE"]
        var used = Set<String>()
        var writes: [(name: String, target: Token, needsForecast: Bool)] = []
        var brief = 1
        var residualPlots = Set<MovingAverage.ResidualPlot>()
        var residualVariables: [Column] = []
        var axis = TimeScaleClauses()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(method.rawValue).")
            guard !clause.tokens[0].quoted else { throw error }
            if try axis.read(clause, in: source, invalid: error) { continue }
            guard let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb })
                      ?? (double && clause.verb == "WEIGHT" ? "WEIGHTS" : nil)
                      ?? (movingAverage && clause.verb == "AVERAGES" ? "SMOOTHED" : nil),
                  used.insert(key).inserted else { throw error }
            if key == "GVARIABLE" {
                let tokens = try expandColumns(Array(clause.tokens.dropFirst()))
                guard !tokens.isEmpty else { throw error }
                residualVariables = try tokens.map { try column($0, in: source) }
                guard Set(residualVariables.map(\.id)).count == residualVariables.count else { throw error }
                continue
            }
            let expected = flags.contains(key) ? 1 : (key == "WEIGHTS" ? (winters ? 4 : 3) : 2)
            guard clause.tokens.count == expected else { throw error }
            if let plot = MovingAverage.ResidualPlot(rawValue: key) {
                residualPlots.insert(plot)
                continue
            }
            switch key {
            case "CENTER": centered = true
            case "ADDITIVE": seasonalModel = .additive
            case "SMPLOT": plotSmoothed = true
            case "NOPLOT": showPlot = false
            case "GFOURPACK": residualPlots.formUnion(MovingAverage.ResidualPlot.allCases)
            case "TITLE":
                guard clause.tokens[1].quoted, !clause.tokens[1].value.isEmpty else { throw error }
                title = clause.tokens[1].value
            case "FORECASTS": horizon = try seriesInteger(clause.tokens[1], sheet: source)
            case "ORIGIN": origin = try seriesInteger(clause.tokens[1], sheet: source)
            case "FIRST": first = try seriesInteger(clause.tokens[1], sheet: source)
            case "BRIEF":
                brief = try seriesInteger(clause.tokens[1], sheet: source)
                guard (0...2).contains(brief) else { throw error }
            case "WEIGHTS":
                guard let alpha = try scalarArgument(clause.tokens[1], sheet: source),
                      let gamma = try scalarArgument(clause.tokens[2], sheet: source) else { throw error }
                if winters {
                    guard let delta = try scalarArgument(clause.tokens[3], sheet: source) else { throw error }
                    winterWeights = .init(level: alpha, trend: gamma, seasonal: delta)
                } else {
                    weights = .init(level: alpha, trend: gamma)
                }
            case "WEIGHT", "INITIAL":
                guard let value = try scalarArgument(clause.tokens[1], sheet: source) else { throw error }
                if key == "WEIGHT" { weight = value }
                else { initial = value }
            default:
                guard outputKeys.contains(key) else { throw error }
                writes.append((key, clause.tokens[1], MovingAverage.Output(rawValue: key)?.needsForecast ?? false))
            }
        }
        let timeAxis = try axis.settings()
        guard horizon > 0 || (origin == nil && writes.allSatisfy { !$0.needsForecast }) else {
            throw SigmaError.invalid("Для начала или сохранения прогноза укажите положительное число FORECASTS.")
        }

        let report: AnalysisRun?
        let output: (String, Int?) throws -> Column
        let observations: Int
        if winters, let length {
            var options = HoltWinters.Options(length: length)
            options.model = seasonalModel
            options.weights = winterWeights
            options.first = first
            options.horizon = horizon
            options.origin = origin
            options.title = title
            options.plotSmoothed = plotSmoothed
            options.showPlot = showPlot
            options.showValues = brief == 2
            options.timeAxis = timeAxis
            let result = try HoltWinters.fit(series, options: options, residualPlots: residualPlots,
                                             residualVariables: residualVariables, cancellation: cancellation)
            report = brief == 0 ? nil : result.report(in: source)
            output = { name, rows in
                if let choice = MovingAverage.Output(rawValue: name) { return result.output(choice, rows: rows) }
                guard let component = HoltWinters.Component(rawValue: name) else {
                    throw SigmaError.invalid("Неизвестный выходной ряд.")
                }
                return result.output(component: component, rows: rows)
            }
            observations = result.actual.count
        } else if let length {
            var options = MovingAverage.Options(length: length)
            options.centered = centered
            options.horizon = horizon
            options.origin = origin
            options.title = title
            options.plotSmoothed = plotSmoothed
            options.showPlot = showPlot
            options.showValues = brief == 2
            options.timeAxis = timeAxis
            let result = try MovingAverage.fit(series, options: options, residualPlots: residualPlots,
                                               residualVariables: residualVariables, cancellation: cancellation)
            report = brief == 0 ? nil : result.report(in: source)
            output = { name, rows in
                guard let choice = MovingAverage.Output(rawValue: name) else { throw SigmaError.invalid("Неизвестный выходной ряд.") }
                return result.output(choice, rows: rows)
            }
            observations = result.actual.count
        } else if double {
            var options = DoubleExponential.Options()
            options.weights = weights
            options.horizon = horizon
            options.origin = origin
            options.title = title
            options.plotSmoothed = plotSmoothed
            options.showPlot = showPlot
            options.showValues = brief == 2
            options.timeAxis = timeAxis
            let result = try DoubleExponential.fit(series, options: options, residualPlots: residualPlots,
                                                    residualVariables: residualVariables, cancellation: cancellation)
            report = brief == 0 ? nil : result.report(in: source)
            output = { name, rows in
                if let choice = MovingAverage.Output(rawValue: name) { return result.output(choice, rows: rows) }
                guard let component = DoubleExponential.Component(rawValue: name) else {
                    throw SigmaError.invalid("Неизвестный выходной ряд.")
                }
                return result.output(component: component, rows: rows)
            }
            observations = result.actual.count
        } else {
            var options = SingleExponential.Options()
            options.weight = weight
            options.initial = initial
            options.horizon = horizon
            options.origin = origin
            options.title = title
            options.plotSmoothed = plotSmoothed
            options.showPlot = showPlot
            options.showValues = brief == 2
            options.timeAxis = timeAxis
            let result = try SingleExponential.fit(series, options: options, residualPlots: residualPlots,
                                                    residualVariables: residualVariables, cancellation: cancellation)
            report = brief == 0 ? nil : result.report(in: source)
            output = { name, rows in
                guard let choice = MovingAverage.Output(rawValue: name) else { throw SigmaError.invalid("Неизвестный выходной ряд.") }
                return result.output(choice, rows: rows)
            }
            observations = result.actual.count
        }

        let destinations = try writes.map { try destination($0.target, in: &sheet) }
        if !destinations.isEmpty {
            let rows = writes.map { $0.needsForecast ? horizon : observations }.max()
            try sheet.storeNumericColumns(writes.map { try output($0.name, rows) }, replacing: destinations)
        }
        return (report.map { [$0] } ?? [], destinations.last)
    }

    private static func trend(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        let inputs = Array(command.main.tokens.dropFirst())
        guard inputs.count == 1 else { throw SigmaError.invalid("Для TREND укажите один числовой ряд.") }
        let series = try column(inputs[0], in: source)
        var options = TrendAnalysis.Options()
        let models: [String: TrendAnalysis.Model] = ["QUADRATIC": .quadratic, "GROWTH": .growth, "SCURVE": .sCurve]
        let flags = ["NOPLOT", "GFOURPACK"] + MovingAverage.ResidualPlot.allCases.map(\.rawValue)
        let keywords = Array(models.keys) + flags + ["FORECASTS", "ORIGIN", "BRIEF", "TITLE", "PRIORS", "WEIGHTS", "GVARIABLE"]
            + TrendAnalysis.Output.allCases.map(\.rawValue)
        var used = Set<String>()
        var writes: [(TrendAnalysis.Output, Token)] = []
        var brief = 1
        var plots = Set<MovingAverage.ResidualPlot>()
        var variables: [Column] = []
        var axis = TimeScaleClauses()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для TREND.")
            guard !clause.tokens[0].quoted else { throw error }
            if try axis.read(clause, in: source, invalid: error) { continue }
            guard let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            let arguments = Array(clause.tokens.dropFirst())
            if let model = models[key] {
                guard arguments.isEmpty, options.model == .linear else { throw error }
                options.model = model
                continue
            }
            switch key {
            case "PRIORS", "WEIGHTS":
                guard (2...3).contains(arguments.count) else { throw error }
                let values = try arguments.map { token in
                    guard let value = try scalarArgument(token, sheet: source) else { throw error }
                    return value
                }
                if key == "PRIORS" { options.priors = values }
                else { options.weights = values }
                continue
            case "GVARIABLE":
                let tokens = try expandColumns(arguments)
                guard !tokens.isEmpty else { throw error }
                variables = try tokens.map { try column($0, in: source) }
                guard Set(variables.map(\.id)).count == variables.count else { throw error }
                continue
            default: break
            }
            guard arguments.count == (flags.contains(key) ? 0 : 1) else { throw error }
            switch key {
            case "NOPLOT": options.showPlot = false
            case "GFOURPACK": plots.formUnion(MovingAverage.ResidualPlot.allCases)
            case "TITLE":
                guard arguments[0].quoted, !arguments[0].value.isEmpty else { throw error }
                options.title = arguments[0].value
            case "FORECASTS":
                options.horizon = try seriesInteger(arguments[0], sheet: source)
                guard options.horizon > 0 else { throw error }
            case "ORIGIN": options.origin = try seriesInteger(arguments[0], sheet: source)
            case "BRIEF":
                brief = try seriesInteger(arguments[0], sheet: source)
                guard (0...2).contains(brief) else { throw error }
                options.showValues = brief == 2
            default:
                if let plot = MovingAverage.ResidualPlot(rawValue: key) { plots.insert(plot) }
                else if let output = TrendAnalysis.Output(rawValue: key) { writes.append((output, arguments[0])) }
                else { throw error }
            }
        }
        options.timeAxis = try axis.settings()
        if options.horizon == 0, writes.contains(where: { $0.0 == .forecast }) {
            throw SigmaError.invalid("Для записи прогноза задайте FORECASTS.")
        }
        let result = try TrendAnalysis.fit(series, options: options, residualPlots: plots,
                                           residualVariables: variables, cancellation: cancellation)
        let destinations = try writes.map { try destination($0.1, in: &sheet) }
        if !destinations.isEmpty {
            let rows = writes.map { $0.0 == .forecast ? result.forecasts.count : result.actual.count }.max()
            try sheet.storeNumericColumns(writes.map { result.output($0.0, rows: rows) }, replacing: destinations)
        }
        return (brief == 0 ? [] : [result.report(in: source)], destinations.last)
    }

    private static func decomposition(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void)
        throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        let arguments = Array(command.main.tokens.dropFirst())
        guard arguments.count == 2 else {
            throw SigmaError.invalid("Для DECOMP укажите числовой ряд и длину сезонного цикла.")
        }
        let series = try column(arguments[0], in: source)
        var options = SeasonalDecomposition.Options(length: try seriesInteger(arguments[1], sheet: source))
        let flags = ["ADDITIVE", "NOTREND", "NOPLOT", "GFOURPACK"] + MovingAverage.ResidualPlot.allCases.map(\.rawValue)
        let keywords = flags + ["FIRST", "FORECASTS", "ORIGIN", "TITLE", "BRIEF", "GVARIABLE"]
            + SeasonalDecomposition.Output.allCases.map(\.rawValue)
        var used = Set<String>()
        var writes: [(SeasonalDecomposition.Output, Token)] = []
        var brief = 1
        var plots = Set<MovingAverage.ResidualPlot>()
        var variables: [Column] = []
        var axis = TimeScaleClauses()

        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для DECOMP.")
            guard !clause.tokens[0].quoted else { throw error }
            if try axis.read(clause, in: source, invalid: error) { continue }
            guard let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            if key == "GVARIABLE" {
                let tokens = try expandColumns(Array(clause.tokens.dropFirst()))
                guard !tokens.isEmpty else { throw error }
                variables = try tokens.map { try column($0, in: source) }
                guard Set(variables.map(\.id)).count == variables.count else { throw error }
                continue
            }
            guard clause.tokens.count == (flags.contains(key) ? 1 : 2) else { throw error }
            switch key {
            case "ADDITIVE": options.model = .additive
            case "NOTREND": options.withTrend = false
            case "NOPLOT": options.showPlot = false
            case "GFOURPACK": plots.formUnion(MovingAverage.ResidualPlot.allCases)
            case "FIRST": options.first = try seriesInteger(clause.tokens[1], sheet: source)
            case "FORECASTS":
                options.horizon = try seriesInteger(clause.tokens[1], sheet: source)
                guard options.horizon > 0 else { throw error }
            case "ORIGIN": options.origin = try seriesInteger(clause.tokens[1], sheet: source)
            case "BRIEF":
                brief = try seriesInteger(clause.tokens[1], sheet: source)
                guard (0...2).contains(brief) else { throw error }
                options.showValues = brief == 2
            case "TITLE":
                guard clause.tokens[1].quoted, !clause.tokens[1].value.isEmpty else { throw error }
                options.title = clause.tokens[1].value
            default:
                if let plot = MovingAverage.ResidualPlot(rawValue: key) { plots.insert(plot) }
                else if let output = SeasonalDecomposition.Output(rawValue: key) { writes.append((output, clause.tokens[1])) }
                else { throw error }
            }
        }
        guard options.horizon > 0 || writes.allSatisfy({ $0.0 != .forecast }) else {
            throw SigmaError.invalid("Для записи прогноза задайте FORECASTS.")
        }
        options.timeAxis = try axis.settings()
        let result = try SeasonalDecomposition.fit(series, options: options, residualPlots: plots, residualVariables: variables,
                                                    cancellation: cancellation)
        let destinations = try writes.map { try destination($0.1, in: &sheet) }
        if !destinations.isEmpty {
            let rows = writes.map { $0.0 == .forecast ? result.forecasts.count : result.actual.count }.max()
            try sheet.storeNumericColumns(writes.map { result.output($0.0, rows: rows) }, replacing: destinations)
        }
        return (brief == 0 ? [] : [result.report(in: source)], destinations.last)
    }

    private struct TimeScaleClauses {
        private var units: [(unit: TimeSeriesAxis.Unit, first: Int?, step: Int?)] = []
        private var months: [Int]?
        private var start: [Int]?
        private var stamps: [Column]?
        private var increment: Int?
        private var index = false

        mutating func read(_ line: SessionSyntax.Line, in sheet: Worksheet, invalid: AtLine) throws -> Bool {
            let aliases: [String: TimeSeriesAxis.Unit] = [
                "D": .day, "M": .month, "Q": .quarter, "Y": .year, "HH": .hour, "MM": .minute, "SS": .second
            ]
            let args = Array(line.tokens.dropFirst())
            if let unit = TimeSeriesAxis.Unit(rawValue: line.verb) ?? aliases[line.verb]
                ?? TimeSeriesAxis.Unit.allCases.first(where: { $0.rawValue.prefix(4) == line.verb }) {
                let monthly = units.isEmpty && unit == .month
                guard args.count <= (monthly ? 12 : 1), units.count < 3, !units.contains(where: { $0.unit == unit }),
                      start == nil, stamps == nil, !index else { throw invalid }
                let ranges = try args.map { try timeUnitRange($0, unit: unit, sheet: sheet) }
                if monthly, ranges.count > 1 || ranges.first?.last != nil {
                    months = ranges.flatMap { range in
                        (range.first...(range.last ?? range.first)).filter { ($0 - range.first).isMultiple(of: range.step ?? 1) }
                    }
                }
                units.append((unit, ranges.first?.first, ranges.first?.step))
                return true
            }
            switch line.verb {
            case "I", "INDEX", "INDE":
                guard args.isEmpty, units.isEmpty, stamps == nil, !index else { throw invalid }
                index = true
            case "START", "STAR":
                guard (1...3).contains(args.count), stamps == nil, start == nil else { throw invalid }
                start = try args.map { try seriesInteger($0, sheet: sheet) }
            case "STAMP", "STAM":
                guard units.isEmpty, !index, start == nil, increment == nil, stamps == nil else { throw invalid }
                let tokens = try expandColumns(args)
                guard (1...3).contains(tokens.count) else { throw invalid }
                stamps = try tokens.map { try column($0, in: sheet) }
            case "INCREMENT", "INCR":
                guard args.count == 1, stamps == nil, increment == nil else { throw invalid }
                increment = try seriesInteger(args[0], sheet: sheet)
            default:
                return false
            }
            return true
        }

        func settings() throws -> TimeSeriesAxis.Settings {
            if let stamps { return .init(scale: .stamps(stamps)) }
            if units.isEmpty {
                guard (start?.count ?? 1) == 1 else {
                    throw SigmaError.invalid("Для индексной шкалы укажите одно начальное значение.")
                }
                return .init(start: start?.first ?? 1, increment: increment ?? 1)
            }
            let innermost = units.last(where: { $0.unit.seconds != nil }) ?? units.first
            let overrides = start.map { $0.map(Optional.some) } ?? units.map(\.first)
            let step = increment ?? (months == nil ? innermost?.step : nil) ?? 1
            let scale = try TimeSeriesAxis.CalendarScale(units: units.map(\.unit), overrides: overrides,
                                                         increment: step, monthsInYear: months)
            return .init(scale: .calendar(scale))
        }
    }

    private struct PlotSmoother {
        let grouping: [Column]
        var options = Lowess.Options()
        var writes: [(TimeSeriesPlot.SmoothOutput, [Token])] = []
        var used = Set<String>()
    }

    private static func chartEstimation(_ tokens: [Token], omits: Bool, length: Int, sheet: Worksheet, invalid: AtLine)
        throws -> (selection: ControlCharts.EstimationSelection, columnID: String?) {
        guard !tokens.isEmpty else { throw invalid }
        var columnID: String?
        let rows: Set<Int>
        if tokens.count == 1, try scalarArgument(tokens[0], sheet: sheet) == nil,
           let source = try find(tokens[0], in: sheet) {
            guard source.kind == .numeric else { throw invalid }
            rows = try Set(source.sampleNumbers.compactMap { $0 }.map { value in
                guard let row = Int(exactly: value), row >= 1, row <= length else { throw invalid }
                return row
            })
            columnID = source.id
        } else {
            rows = try plotRows(tokens, length: length, in: sheet, invalid: invalid)
        }
        guard !rows.isEmpty else { throw invalid }
        return (.init(rows: rows, omits: omits), columnID)
    }

    private static func chartTests(_ tokens: [Token], maximum: Int, sheet: Worksheet, invalid: AtLine)
        throws -> (rules: [Int], columnID: String?) {
        guard let first = tokens.first else { throw invalid }
        var rules: [Int] = []
        func append(_ value: Double) throws {
            guard let rule = Int(exactly: value), (0...maximum).contains(rule) else { throw invalid }
            if !rules.contains(rule) { rules.append(rule) }
        }
        var columnID: String?
        if tokens.count == 1, first.quoted || !first.value.contains(":"), try scalarArgument(first, sheet: sheet) == nil {
            let source = try column(first, in: sheet)
            guard source.kind == .numeric else { throw invalid }
            for cell in source.values {
                if let value = cell.number { try append(value) }
            }
            guard !rules.isEmpty else { throw invalid }
            columnID = source.id
        } else {
            for token in tokens {
                if !token.quoted, token.value.contains(":") {
                    let range = token.value.split(separator: ":", omittingEmptySubsequences: false)
                    guard range.count == 2, let start = Int(range[0]), let end = Int(range[1]),
                          (1...maximum).contains(start), (start...maximum).contains(end) else { throw invalid }
                    for value in start...end { try append(Double(value)) }
                } else {
                    guard let value = try scalarArgument(token, sheet: sheet) else { throw invalid }
                    try append(value)
                }
            }
        }
        guard !rules.contains(0) || rules == [0] else { throw invalid }
        return (rules == [0] ? [] : rules, columnID)
    }

    private static func attributeControlChart(_ command: Command, kind: ControlChartKind,
                                              in sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        let args = Array(command.main.tokens.dropFirst())
        guard args.count == (kind == .c ? 1 : 2) else {
            throw SigmaError.invalid(kind == .c ? "Укажите столбец числа дефектов."
                : "Укажите столбец счётчиков и размер выборки или столбец размеров.")
        }
        let counts = try column(args[0], in: sheet)
        guard counts.kind == .numeric else { throw SigmaError.invalid("Укажите числовой столбец счётчиков.") }
        let data = counts.numbers
        var sizes: [Double?]?
        var inputs = [counts.name]
        var sources = [counts.id]
        var parameters: [String] = []
        if kind != .c {
            if let size = try scalarArgument(args[1], sheet: sheet) {
                sizes = Array(repeating: size, count: data.count)
                parameters.append("Размер каждой выборки \(size.formatted())")
            } else {
                let source = try column(args[1], in: sheet)
                guard source.kind == .numeric else { throw SigmaError.invalid("Укажите числовой столбец размеров.") }
                sizes = source.numbers
                inputs.append(source.name)
                sources.append(source.id)
            }
        }

        let binomial = kind == .p || kind == .np || kind == .laneyP
        let historical = binomial ? "P" : "MU"
        let keys = ["STAMP", "HPROCESS", "VALUES", "OMIT", "ESTIMATE", "SUBGROUP", "TEST", "DEFTEST", "TITLE", "ZSIGMA", historical]
        var seen = Set<String>()
        var stamps: [Column] = []
        var stageColumn: Column?
        var startValues: Set<Cell>?
        var estimation: ControlCharts.EstimationSelection?
        var assumedSize: Double?
        var tests: [Int] = [1]
        var width = 3.0
        var lengths: [Int: Int] = [:]
        var means: [Double?] = []
        var sigmas: [Double?] = []
        var title: String?
        for line in command.subcommands where !line.tokens.isEmpty {
            let tokens = Array(line.tokens.dropFirst())
            let invalid = AtLine(number: line.number, detail: "Проверьте подкоманду \(line.verb) карты \(command.main.verb).")
            guard !line.tokens[0].quoted, let key = keys.first(where: { $0 == line.verb || $0.prefix(4) == line.verb }),
                  seen.insert(key).inserted else { throw invalid }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet) else { throw invalid }
                return value
            }
            switch key {
            case "STAMP":
                let selected = try expandColumns(tokens)
                guard (1...3).contains(selected.count) else { throw invalid }
                stamps = try selected.map { try column($0, in: sheet) }
                sources += stamps.map(\.id)
            case "HPROCESS":
                guard tokens.count == 1 else { throw invalid }
                let source = try column(tokens[0], in: sheet)
                stageColumn = source
                sources.append(source.id)
            case "VALUES":
                guard let stageColumn else { throw invalid }
                let values = try chartStageStartValues(tokens, stage: stageColumn, sheet: sheet, invalid: invalid)
                startValues = values.values
                if let source = values.source { sources.append(source) }
            case "OMIT", "ESTIMATE":
                guard estimation == nil else { throw invalid }
                let selected = try chartEstimation(tokens, omits: key == "OMIT", length: data.count, sheet: sheet, invalid: invalid)
                estimation = selected.selection
                if let id = selected.columnID { sources.append(id) }
            case "SUBGROUP":
                guard kind != .c, tokens.count == 1 else { throw invalid }
                let size = try number(tokens[0])
                guard size.isFinite, size > 0, !binomial || size.rounded(.towardZero) == size else { throw invalid }
                assumedSize = size
            case "TEST":
                let selection = try chartTests(tokens, maximum: 4, sheet: sheet, invalid: invalid)
                tests = selection.rules
                if let id = selection.columnID { sources.append(id) }
            case "DEFTEST":
                guard !tokens.isEmpty, tokens.count.isMultiple(of: 2) else { throw invalid }
                var defined = Set<Int>()
                for index in stride(from: 0, to: tokens.count, by: 2) {
                    guard let rule = Int(exactly: try number(tokens[index])), (1...4).contains(rule),
                          defined.insert(rule).inserted else { throw invalid }
                    let value = try number(tokens[index + 1])
                    if rule == 1 {
                        guard value > 0 else { throw invalid }
                        width = value
                    } else {
                        guard let length = Int(exactly: value),
                              ControlCharts.attributeTestLengthRanges[rule]?.contains(length) == true else { throw invalid }
                        lengths[rule] = length
                    }
                }
            case "TITLE":
                guard tokens.count == 1, tokens[0].quoted, !tokens[0].value.isEmpty else { throw invalid }
                title = tokens[0].value
            case "ZSIGMA":
                guard kind.isLaney else { throw invalid }
                let historical = try chartHistoricalValues(tokens, sheet: sheet, invalid: invalid)
                guard historical.values.compactMap({ $0 }).allSatisfy({ $0 > 0 }) else { throw invalid }
                sigmas = historical.values
                if let source = historical.source { sources.append(source) }
            default:
                let historical = try chartHistoricalValues(tokens, sheet: sheet, invalid: invalid)
                means = historical.values
                if let source = historical.source { sources.append(source) }
            }
        }
        guard sizes == nil || sizes?.count == data.count else {
            throw SigmaError.invalid("Проверьте размер выборки и длину столбца размеров.")
        }
        let stages = try ControlCharts.stageRanges(data, column: stageColumn, starts: startValues, cancellation: cancellation)
        guard means.count <= 1 || means.count == stages.count else {
            throw SigmaError.invalid("Задайте один исторический параметр или по одному значению для каждой стадии.")
        }
        guard sigmas.count <= 1 || sigmas.count == stages.count else {
            throw SigmaError.invalid("Задайте одно историческое σZ или по одному значению для каждой стадии.")
        }
        let rateLabel = binomial ? "Доля дефектных изделий" : kind == .c ? "Среднее число дефектов" : "Дефекты на единицу"
        if means.count == 1, let mean = means[0] {
            parameters.append("Историческое значение \(mean.formatted())")
        } else if means.contains(where: { $0 != nil }) {
            parameters.append("Исторические значения " + means.map { $0?.formatted() ?? "*" }.joined(separator: " · "))
        }
        if let stageColumn { parameters.append("Стадии по \(stageColumn.name)") }
        if !stamps.isEmpty { parameters.append("Метки по " + stamps.map(\.name).joined(separator: ", ")) }
        let commandLines = command.text.components(separatedBy: .newlines)
        parameters += ControlCharts.controlChartNotes(lines: commandLines)
        let rules = tests.map { rule in lengths[rule].map { "\(rule) (\($0) точек)" } ?? String(rule) }
        parameters += ["Границы \(width.formatted())σ", rules.isEmpty ? "Правила выключены" : "Правила " + rules.joined(separator: ", ")]
        var points: [ControlChartPoint] = []
        var summaries: [[Cell]] = []
        var observed = 0
        var center = 0.0
        var sigmaZ: Double?
        var axisLabel: String?
        for (index, stage) in stages.enumerated() {
            try cancellation()
            let mean = means.count > 1 ? means[index] : (means.first ?? nil)
            let sigma = sigmas.count > 1 ? sigmas[index] : (sigmas.first ?? nil)
            let result: AttributeChartResult
            do {
                result = try ControlCharts.attributes(kind, counts: Array(data[stage.range]),
                    sizes: sizes.map { Array($0[stage.range]) },
                    options: .init(orderedTests: tests, limitWidth: width, historicalMean: mean, historicalSigma: sigma),
                    stamps: stamps, testLengths: lengths, firstRow: stage.range.lowerBound, stage: stage.label,
                    estimation: estimation, assumedSize: assumedSize)
            } catch {
                guard let label = stage.label else { throw error }
                throw SigmaError.invalid("Стадия «\(label)», строка \(stage.range.lowerBound + 1). \(error.localizedDescription)")
            }
            points += result.series.points
            axisLabel = result.series.axisLabel
            observed += result.subgroups
            center = result.center
            sigmaZ = result.sigmaZ
            if let label = stage.label {
                var summary: [Cell] = [.text(label), .number(Double(stage.range.lowerBound + 1)),
                                       .number(Double(stage.range.upperBound)), .number(Double(result.subgroups)), .number(center)]
                if let sigmaZ { summary.append(.number(sigmaZ)) }
                summaries.append(summary)
            }
        }
        let chart = ControlChartSeries(kind: kind, points: points, unit: nil, axisLabel: axisLabel)
        var metrics = [AnalysisMetric("Выборок", Double(observed)),
                       AnalysisMetric("Пропущено выборок", Double(data.count - observed))]
        if stages.count == 1 { metrics.append(.init(rateLabel, center)) }
        if summaries.isEmpty, let sigmaZ { metrics.append(.init(ControlChartTables.laneySigmaTitle, sigmaZ)) }
        let symbol = kind.attributeSymbol ?? kind.rawValue.uppercased()
        let chartTitle = kind.isLaney ? "Карта Лейни \(symbol)" : "Контрольная карта \(symbol)"
        var run = AnalysisRun(title: title ?? chartTitle, worksheet: sheet.name,
                              worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: inputs,
                              parameters: parameters, metrics: metrics, controlCharts: [chart])
        run.minitabCommandLines = commandLines
        var uniqueSources = Set<String>()
        run.minitabSourceColumns = sources.filter { uniqueSources.insert($0).inserted }
        run.minitabTables = [ControlChartTables.table(chart)]
        if !summaries.isEmpty {
            run.minitabTables?.append(.init(section: nil, title: "Стадии процесса",
                headers: ["Стадия", "Первая строка", "Последняя строка", "Выборок", rateLabel] + (kind.isLaney ? ["σZ"] : []),
                rows: summaries))
        } else if let sigmaZ {
            run.minitabTables?.append(ControlChartTables.laneySigmaTable(sigmaZ))
        }
        return run
    }

    private static func chartStageStartValues(_ tokens: [Token], stage: Column, sheet: Worksheet, invalid: AtLine)
        throws -> (values: Set<Cell>, source: String?) {
        guard !tokens.isEmpty else { throw invalid }
        if tokens.count == 1, !tokens[0].quoted, tokens[0].value.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil {
            let source = try column(tokens[0], in: sheet)
            let values = Set(source.values.filter { $0 != .missing })
            guard !values.isEmpty else { throw invalid }
            return (values, source.id)
        }
        let values = try tokens.map { token -> Cell in
            switch stage.kind {
            case .text: return .text(token.value)
            case .numeric:
                guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
                return .number(value)
            case .dateSerial:
                guard let value = WorksheetDates.editedSerial(token.value, display: stage.dateDisplay ?? .dateTime) else { throw invalid }
                return .number(value)
            }
        }
        return (Set(values), nil)
    }

    private static func chartHistoricalValues(_ tokens: [Token], sheet: Worksheet, invalid: AtLine)
        throws -> (values: [Double?], source: String?) {
        guard !tokens.isEmpty else { throw invalid }
        if tokens.count == 1, tokens[0].value != "*", try scalarArgument(tokens[0], sheet: sheet) == nil {
            let source = try column(tokens[0], in: sheet)
            let values = source.sampleNumbers
            guard source.kind == .numeric, !values.isEmpty, values.compactMap({ $0 }).allSatisfy(\.isFinite) else { throw invalid }
            return (values, source.id)
        }
        let values = try tokens.map { token -> Double? in
            if !token.quoted && token.value == "*" { return nil }
            guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
            return value
        }
        return (values, nil)
    }

    private static func measurementControlCharts(_ command: Command, method: ControlCharts.MeasurementMethod,
                                                in sheet: Worksheet, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let args = Array(command.main.tokens.dropFirst())
        var dispersion = method.dispersion
        var rowColumns: [Token]?
        var pooled = method == .xbar
        var settings = ControlCharts.MeasurementSettings()
        var seen = Set<String>()
        let dispersionOnly = method == .rangeOnly || method == .deviationOnly
        var options = ["STAMP", "SIGMA", "TEST", "DEFTEST", "TITLE", "OMIT", "ESTIMATE"]
        if !dispersionOnly { options.append("MU") }
        options += dispersion == nil ? ["HPROCESS", "VALUES", "RSPAN", "AMR", "MMR"] : ["RSUB", "POOLED", "BIASED", "UNBIASED"]
        if method == .individuals { options += ["SRMSSD", "BIASED", "UNBIASED"] }
        if method == .xbar { options += ["AMR", "MMR", "SRMSSD", "RSPAN"] }
        if method == .xbar || dispersion == .range { options.append("RBAR") }
        if method == .xbar || dispersion == .standardDeviation { options.append("SBAR") }
        var title: String?
        for line in command.subcommands where !line.tokens.isEmpty {
            let tokens = Array(line.tokens.dropFirst())
            let invalid = AtLine(number: line.number, detail: "Проверьте подкоманду \(line.verb) карты \(method.rawValue).")
            guard !line.tokens[0].quoted, let key = options.first(where: { $0 == line.verb || $0.prefix(4) == line.verb }),
                  seen.insert(key).inserted else { throw invalid }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
                return value
            }
            switch key {
            case "OMIT", "ESTIMATE":
                guard settings.estimation == nil else { throw invalid }
                let selected = try chartEstimation(tokens, omits: key == "OMIT", length: sheet.rowCount, sheet: sheet, invalid: invalid)
                settings.estimation = selected.selection
                settings.estimationColumnID = selected.columnID
            case "HPROCESS":
                guard tokens.count == 1 else { throw invalid }
                settings.stage = try column(tokens[0], in: sheet)
            case "STAMP":
                let selected = try expandColumns(tokens)
                guard (1...3).contains(selected.count) else { throw invalid }
                settings.stamps = try selected.map { try column($0, in: sheet) }
            case "RSUB":
                guard args.isEmpty, !tokens.isEmpty else { throw invalid }
                rowColumns = tokens
            case "BIASED", "UNBIASED":
                guard tokens.isEmpty, seen.intersection(["BIASED", "UNBIASED"]).count == 1 else { throw invalid }
                settings.unbiasSigma = key == "UNBIASED"
            case "AMR", "MMR", "SRMSSD":
                guard tokens.isEmpty, seen.intersection(["AMR", "MMR", "SRMSSD"]).count == 1,
                      let estimate = NormalCapability.Estimator(rawValue: key) else { throw invalid }
                settings.singletonEstimate = estimate
            case "POOLED", "RBAR", "SBAR":
                guard tokens.isEmpty, seen.intersection(["POOLED", "RBAR", "SBAR"]).count == 1 else { throw invalid }
                pooled = key == "POOLED"
                if key == "RBAR" { dispersion = .range }
                if key == "SBAR" { dispersion = .standardDeviation }
            case "VALUES":
                guard let stage = settings.stage else { throw invalid }
                settings.startValues = try chartStageStartValues(tokens, stage: stage, sheet: sheet, invalid: invalid).values
            case "MU", "SIGMA":
                let values = try chartHistoricalValues(tokens, sheet: sheet, invalid: invalid).values
                if key == "MU" { settings.means = values }
                else {
                    guard values.compactMap({ $0 }).allSatisfy({ $0 > 0 }) else { throw invalid }
                    settings.sigmas = values
                }
            case "RSPAN":
                guard tokens.count == 1, let span = Int(exactly: try number(tokens[0])), (2...99).contains(span) else { throw invalid }
                settings.span = span
            case "TEST":
                let selection = try chartTests(tokens, maximum: dispersionOnly || method == .movingRange ? 4 : 8,
                                               sheet: sheet, invalid: invalid)
                settings.tests = selection.rules
                settings.testColumnID = selection.columnID
            case "DEFTEST":
                guard !tokens.isEmpty, tokens.count.isMultiple(of: 2) else { throw invalid }
                var defined = Set<Int>()
                for index in stride(from: 0, to: tokens.count, by: 2) {
                    guard let rule = Int(exactly: try number(tokens[index])),
                          (1...(dispersionOnly || method == .movingRange ? 4 : 8)).contains(rule),
                          defined.insert(rule).inserted else { throw invalid }
                    let value = try number(tokens[index + 1])
                    if rule == 1 {
                        guard (1...6).contains(value) else { throw invalid }
                        settings.width = value
                    } else {
                        guard let count = Int(exactly: value),
                              ControlCharts.measurementSensitivityRanges[rule]?.contains(count) == true else { throw invalid }
                        settings.testLengths[rule] = (rule == 5 || rule == 6) ? count + 1 : count
                    }
                }
            case "TITLE":
                guard tokens.count == 1, tokens[0].quoted, !tokens[0].value.isEmpty else { throw invalid }
                title = tokens[0].value
            default: throw invalid
            }
        }
        let lines = command.text.components(separatedBy: .newlines)
        if seen.contains("UNBIASED"), !pooled, settings.singletonEstimate != .successive {
            throw SigmaError.invalid("UNBIASED применяется с объединённой оценкой σ или SRMSSD.")
        }
        let inputs: [Token]
        let layout: ControlCharts.SubgroupLayout?
        if let rowColumns {
            inputs = rowColumns
            layout = .rows
        } else if dispersion != nil {
            guard args.count >= 2, let group = args.last else {
                throw SigmaError.invalid("Укажите измерения и подгруппы или используйте RSUB.")
            }
            inputs = Array(args.dropLast())
            if let size = try scalarArgument(group, sheet: sheet) {
                guard let integer = Int(exactly: size) else {
                    throw SigmaError.invalid("Укажите целый размер подгруппы.")
                }
                layout = .size(integer)
            } else {
                layout = .identifiers(try column(group, in: sheet))
            }
        } else {
            inputs = args
            layout = nil
        }
        let columns = try expandColumns(inputs).map { try column($0, in: sheet) }
        guard !columns.isEmpty, Set(columns.map(\.id)).count == columns.count else {
            throw SigmaError.invalid("Выберите один или несколько разных столбцов измерений.")
        }
        func reportTitle(for column: Column) -> String? {
            title ?? (columns.count > 1 ? method.title + " · " + column.name : nil)
        }
        if let dispersion, let layout {
            if case .rows = layout {
                return [try ControlCharts.subgroupReport(method, dispersion: dispersion, columns: columns,
                    layout: layout, in: sheet, settings: settings, pooled: pooled, command: lines, title: title,
                    cancellation: cancellation)]
            }
            return try columns.map { column in
                try ControlCharts.subgroupReport(method, dispersion: dispersion, columns: [column],
                    layout: layout, in: sheet, settings: settings, pooled: pooled, command: lines, title: reportTitle(for: column),
                    cancellation: cancellation)
            }
        }
        return try columns.map { column in
            try ControlCharts.individualReport(method, column: column, in: sheet, settings: settings,
                                               command: lines, title: reportTitle(for: column), cancellation: cancellation)
        }
    }

    private static func multivariateControlChart(_ command: Command, method: MultivariateControlChart.Method,
                                                 sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        let args = Array(command.main.tokens.dropFirst())
        guard args.count >= 2, let selector = args.last else {
            throw SigmaError.invalid("Для \(method.rawValue) укажите переменные и размер или метки подгрупп.")
        }
        let columns = try expandColumns(Array(args.dropLast())).map { try column($0, in: sheet) }
        let grouping: MultivariateControlChart.Grouping = try selector.number == nil
            ? .identifiers(column(selector, in: sheet)) : .size(seriesInteger(selector, sheet: sheet))
        var historicalCovariance: Int?
        var ewma = MultivariateControlChart.EWMAOptions()
        var seen = Set<String>()
        for option in command.subcommands where !option.tokens.isEmpty {
            let args = Array(option.tokens.dropFirst())
            let key = option.verb
            guard seen.insert(key).inserted else { throw SigmaError.invalid("Подкоманда \(key) повторяется.") }
            if key == "SIGMA", method == .variance || method == .mewma,
               args.count == 1, let id = try matrixNumber(args[0], in: sheet) {
                historicalCovariance = id
                continue
            }
            guard method == .mewma, ["ARL", "WEIGHT", "MU"].contains(key),
                  args.count == (key == "MU" ? columns.count : 1) else {
                throw SigmaError.invalid("Проверьте подкоманду \(key) команды \(method.rawValue).")
            }
            let numbers = try args.map { token in
                guard let value = try scalarArgument(token, sheet: sheet) else {
                    throw SigmaError.invalid("Укажите числовое значение для \(key).")
                }
                return value
            }
            switch key {
            case "ARL": ewma.averageRunLength = numbers[0]
            case "WEIGHT": ewma.weight = numbers[0]
            default: ewma.historicalMeans = numbers
            }
        }
        return try MultivariateControlChart.report(in: sheet, columns: columns, grouping: grouping, method: method,
                                                   historicalCovariance: historicalCovariance, ewma: ewma,
                                                   cancellation: cancellation)
    }

    private static func timeWeightedChart(_ command: Command, method: TimeWeightedCharts.Method,
                                          sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        let args = Array(command.main.tokens.dropFirst())
        var options = TimeWeightedCharts.Options()
        var rowColumns: [Column]?
        var seen = Set<String>()
        for item in command.subcommands where !item.tokens.isEmpty {
            let key = item.verb
            guard seen.insert(key).inserted else { throw SigmaError.invalid("Подкоманда \(key) повторяется.") }
            let values = Array(item.tokens.dropFirst())
            if key == "RSUB" {
                rowColumns = try expandColumns(values).map { try column($0, in: sheet) }
                continue
            }
            let accepted = switch method {
            case .cusum: ["SIGMA", "TARGET", "PLAN"]
            case .vMask: ["SIGMA", "TARGET", "PLAN", "VMASK", "SUBGROUP"]
            case .ewma: ["SIGMA", "MU", "WEIGHT", "DEFTEST"]
            case .movingAverage: ["SIGMA", "MU", "SPAN", "DEFTEST"]
            case .zone: ["SIGMA", "MU", "WEIGHT", "RESET"]
            }
            if method == .vMask && key == "VMASK" && values.isEmpty { continue }
            let count = switch key {
            case "PLAN", "DEFTEST": 2
            case "RESET": 0
            case "WEIGHT": method == .zone ? 4 : 1
            default: 1
            }
            guard accepted.contains(key), values.count == count else {
                throw SigmaError.invalid("Проверьте подкоманду \(key) для \(method.rawValue).")
            }
            let numbers = try values.map { token in
                guard let value = try scalarArgument(token, sheet: sheet) else {
                    throw SigmaError.invalid("Введите числовое значение для \(key).")
                }
                return value
            }
            switch key {
            case "SIGMA": options.sigma = numbers[0]
            case "TARGET", "MU": options.target = numbers[0]
            case "WEIGHT":
                if method == .zone { options.zoneWeights = numbers }
                else { options.weight = numbers[0] }
            case "RESET": options.zoneReset = true
            case "SPAN":
                guard let length = Int(exactly: numbers[0]) else {
                    throw SigmaError.invalid("Длина окна должна быть целым числом.")
                }
                options.length = length
            case "DEFTEST":
                guard numbers[0] == 1 else { throw SigmaError.invalid("Для DEFTEST поддерживается тест 1.") }
                options.width = numbers[1]
            case "PLAN":
                options.width = numbers[0]
                options.allowance = numbers[1]
            case "VMASK", "SUBGROUP":
                guard let integer = Int(exactly: numbers[0]) else {
                    throw SigmaError.invalid("Укажите целое число для \(key).")
                }
                if key == "VMASK" { options.maskOrigin = integer }
                else { options.maskSubgroupSize = integer }
            default: break
            }
        }
        let columns: [Column]
        let grouping: NormalCapability.Grouping
        if let rowColumns {
            guard args.isEmpty || (args.count == 1 && args[0].number == 1) else {
                throw SigmaError.invalid("Для RSUB укажите одну модель.")
            }
            columns = rowColumns
            grouping = .acrossRows
        } else {
            guard let first = args.first, args.count <= 2 else {
                throw SigmaError.invalid("Укажите столбец измерений и размер или метки подгрупп.")
            }
            columns = [try column(first, in: sheet)]
            if args.count == 2 {
                let selector = args[1]
                grouping = try selector.number == nil ? .identifiers(column(selector, in: sheet))
                    : .size(seriesInteger(selector, sheet: sheet))
            } else {
                grouping = .size(1)
            }
        }
        return try TimeWeightedCharts.report(in: sheet, columns: columns, grouping: grouping, method: method,
                                             options: options, cancellation: cancellation)
    }

    private static func processRunCharts(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let args = Array(command.main.tokens.dropFirst())
        guard let first = args.first, args.count <= 2 else {
            throw SigmaError.invalid("Укажите столбец измерений и размер или метки подгрупп.")
        }
        var summary = ProcessRunChart.Summary.mean
        var title: String?
        var rowModels: [[Column]] = []
        var seen = Set<String>()
        for item in command.subcommands where !item.tokens.isEmpty {
            let key = item.verb
            guard key == "RSUB" || seen.insert(key).inserted else {
                throw SigmaError.invalid("Подкоманда \(key) повторяется.")
            }
            let values = Array(item.tokens.dropFirst())
            switch key {
            case "MEDIANS":
                guard values.isEmpty else { throw SigmaError.invalid("MEDIANS выполняется без аргументов.") }
                summary = .median
            case "TITLE", "WTITLE":
                guard values.count == 1, let value = values.first, value.quoted else {
                    throw SigmaError.invalid("Укажите заголовок в кавычках.")
                }
                title = value.value
            case "RSUB":
                let last = values.last?.number
                let modelCount = last == nil ? 1 : last.flatMap { Int(exactly: $0) } ?? 0
                let tokens = last == nil ? values : Array(values.dropLast())
                let columns = try expandColumns(tokens).map { try column($0, in: sheet) }
                guard (1...128).contains(modelCount), columns.count >= modelCount, columns.count.isMultiple(of: modelCount) else {
                    throw SigmaError.invalid("Разделите столбцы RSUB поровну между моделями.")
                }
                let width = columns.count / modelCount
                rowModels += stride(from: 0, to: columns.count, by: width).map { Array(columns[$0..<($0 + width)]) }
                guard rowModels.count <= 128 else { throw Statistics.rangeError }
            default:
                throw SigmaError.invalid("Неподдерживаемая подкоманда RUNCHART «\(key)».")
            }
        }
        if let number = first.number {
            guard args.count == 1, !rowModels.isEmpty, Int(exactly: number) == rowModels.count else {
                throw SigmaError.invalid("Укажите число моделей RUNCHART и соответствующие столбцы RSUB.")
            }
            return try rowModels.map {
                try ProcessRunChart.report(in: sheet, columns: $0, subgroups: .rows, summary: summary,
                                            title: title, cancellation: cancellation)
            }
        }
        guard rowModels.isEmpty else { throw SigmaError.invalid("Для RSUB укажите число моделей после RUNCHART.") }
        let measurements = try column(first, in: sheet)
        let subgroups: ProcessRunChart.Subgroups
        if let selector = args.dropFirst().first {
            subgroups = try selector.number == nil ? .identifiers(column(selector, in: sheet))
                : .blocks(seriesInteger(selector, sheet: sheet))
        } else {
            subgroups = .blocks(1)
        }
        return [try ProcessRunChart.report(in: sheet, columns: [measurements], subgroups: subgroups,
                                           summary: summary, title: title, cancellation: cancellation)]
    }

    private static func pareto(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        guard command.main.tokens.count == 2, let token = command.main.tokens.last else {
            throw SigmaError.invalid("Укажите один столбец дефектов для PARETO.")
        }
        let defects = try column(token, in: sheet)
        var frequencies: Column?, by: Column?
        var options = ParetoAnalysis.Options()
        var seen = Set<String>()
        for item in command.subcommands where !item.tokens.isEmpty {
            let key = item.verb
            guard seen.insert(key).inserted else { throw SigmaError.invalid("Подкоманда \(key) повторяется.") }
            let args = item.tokens.dropFirst()
            switch key {
            case "COUNTS", "BY":
                guard args.count == 1, let token = args.first else {
                    throw SigmaError.invalid("Укажите столбец для \(key).")
                }
                let selected = try column(token, in: sheet)
                if key == "COUNTS" { frequencies = selected } else { by = selected }
            case "OTHERS":
                guard !seen.contains("NOOTHERS"), args.count == 1, let token = args.first,
                      let cut = try scalarArgument(token, sheet: sheet) else {
                    throw SigmaError.invalid("Укажите процент для OTHERS или используйте NOOTHERS.")
                }
                options.combineAfter = cut
            case "NOOTHERS", "SEPARATE", "INDEPEND", "NOCUMULATIVE":
                guard args.isEmpty, !(key == "NOOTHERS" && seen.contains("OTHERS")),
                      !(seen.contains("SEPARATE") && seen.contains("INDEPEND")) else {
                    throw SigmaError.invalid("Проверьте совместимость подкоманды \(key) и её аргументы.")
                }
                switch key {
                case "NOOTHERS": options.combineAfter = nil
                case "SEPARATE": options.layout = .separate
                case "INDEPEND": options.layout = .independent
                default: options.showCumulative = false
                }
            case "TITLE", "WTITLE", "XLABEL", "YLABEL":
                guard args.count == 1, let label = args.first, label.quoted else {
                    throw SigmaError.invalid("Укажите подпись для \(key) в кавычках.")
                }
                if key == "XLABEL" { options.xLabel = label.value }
                else if key == "YLABEL" { options.yLabel = label.value }
                else { options.title = label.value }
            default:
                throw SigmaError.invalid("Неподдерживаемая подкоманда PARETO «\(key)».")
            }
        }
        guard options.layout == .combined || by != nil else {
            throw SigmaError.invalid("SEPARATE и INDEPEND требуют столбца BY.")
        }
        return try ParetoAnalysis.report(in: sheet, defects: defects, frequencies: frequencies, by: by,
                                          options: options, cancellation: cancellation)
    }

    private static func barCharts(_ command: Command, classic: Bool, sheet: Worksheet,
                                  cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let args = Array(command.main.tokens.dropFirst())
        guard !args.isEmpty else { throw SigmaError.invalid("Укажите категориальные столбцы диаграммы.") }
        if classic {
            guard !command.subcommands.contains(where: { !$0.tokens.isEmpty }) else {
                throw SigmaError.invalid("Подкоманды для CHART не поддерживаются. Для рядов используйте NCHART.")
            }
            if args.count > 1, !args[1].quoted, args[1].value == "(" {
                guard !args[0].quoted, let statistic = HeatmapAnalysis.Statistic(rawValue: args[0].value.uppercased()),
                      let close = args.firstIndex(where: { !$0.quoted && $0.value == ")" }),
                      close >= 3, close + 3 == args.count, !args[close + 1].quoted, args[close + 1].value == "*" else {
                    throw SigmaError.invalid("Укажите показатель, измерения и категорию в CHART, например CHART SUM(C2)*C1.")
                }
                let categories = try column(args[close + 2], in: sheet)
                return try expandColumns(Array(args[2..<close])).map {
                    try BarChartAnalysis.report(in: sheet, categories: categories, series: nil,
                                                response: column($0, in: sheet), statistic: statistic, cancellation: cancellation)
                }
            }
            return try expandColumns(args).map {
                try BarChartAnalysis.report(in: sheet, categories: column($0, in: sheet), series: nil,
                                            response: nil, statistic: .count, cancellation: cancellation)
            }
        }
        guard args.count <= 2 else { throw SigmaError.invalid("Укажите один или два категориальных столбца для NCHART.") }
        let axes = try args.map { try column($0, in: sheet) }
        var response: Column?, calculation: HeatmapAnalysis.Statistic?, group: Column?
        var stacked = false
        var seen = Set<String>()
        for item in command.subcommands where !item.tokens.isEmpty {
            guard seen.insert(item.verb).inserted else { throw SigmaError.invalid("Подкоманда \(item.verb) повторяется.") }
            let tokens = item.tokens.dropFirst()
            switch item.verb {
            case "FUNCTION", "CLUSTER", "STACK":
                guard tokens.count == 1, let token = tokens.first else {
                    throw SigmaError.invalid("Укажите ровно один столбец для \(item.verb).")
                }
                let selected = try column(token, in: sheet)
                if item.verb == "FUNCTION" {
                    response = selected
                } else {
                    guard axes.count == 2, axes.contains(where: { $0.id == selected.id }), group == nil else {
                        throw SigmaError.invalid("Выберите одну из двух категорий для рядов NCHART.")
                    }
                    group = selected
                    stacked = item.verb == "STACK"
                }
            case "OVERLAY", "CATONLY":
                guard tokens.isEmpty else { throw SigmaError.invalid("\(item.verb) выполняется без аргументов.") }
            default:
                guard tokens.isEmpty, calculation == nil, let statistic = HeatmapAnalysis.Statistic(rawValue: item.verb) else {
                    throw SigmaError.invalid("Неподдерживаемая подкоманда NCHART «\(item.verb)».")
                }
                calculation = statistic
            }
        }
        let series = group ?? axes.dropFirst().first
        guard let categories = axes.first(where: { $0.id != series?.id }) else {
            throw SigmaError.invalid("Выберите разные столбцы для категорий и рядов.")
        }
        return [try BarChartAnalysis.report(in: sheet, categories: categories, series: series, response: response,
                                             statistic: calculation ?? (response == nil ? .count : .mean),
                                             stacked: stacked, cancellation: cancellation)]
    }

    private static func validatePanelLayout(_ layout: MinitabProjectGraph.IndividualValuePlot.PanelLayout,
                                            byVariable: Bool, byCategory: Bool) throws {
        if layout.variablesFirst != nil && !(byVariable && byCategory) {
            throw SigmaError.invalid("VFIRST и VLAST требуют панелей по переменным и категориям.")
        }
        if (layout.rows != nil || layout.margin != nil) && !(byVariable || byCategory) {
            throw SigmaError.invalid("Для RC или MARGIN включите панели.")
        }
    }

    private static func setPanelLayout(_ layout: inout MinitabProjectGraph.IndividualValuePlot.PanelLayout,
                                       key: String, args: [Token], sheet: Worksheet, error: AtLine) throws {
        switch key {
        case "VFIRST", "VLAST":
            guard layout.variablesFirst == nil else { throw error }
            layout.variablesFirst = key == "VFIRST"
        case "RC":
            guard args.count == 2, let rows = try scalarArgument(args[0], sheet: sheet),
                  let columns = try scalarArgument(args[1], sheet: sheet),
                  (1...32).contains(rows), (1...32).contains(columns),
                  let rowCount = Int(exactly: rows), let columnCount = Int(exactly: columns) else { throw error }
            layout.rows = rowCount
            layout.columns = columnCount
        case "MARGIN":
            guard args.count == 1, let margin = try scalarArgument(args[0], sheet: sheet),
                  (0...0.25).contains(margin) else { throw error }
            layout.margin = margin
        default: throw error
        }
    }

    private static func categoryPlot(_ command: Command, arguments: [Token], sheet: Worksheet, verb: Verb,
                                      cancellation: () throws -> Void) throws -> (AnalysisRun, GraphExport?) {
        typealias Format = GraphExport.RasterFormat
        var file: String?, format: GraphExport.FileFormat?, dpi: Double?
        func matches(_ token: Token, _ symbol: String) -> Bool { !token.quoted && token.value == symbol }
        let separator = arguments.firstIndex { matches($0, "*") } ?? arguments.endIndex
        var response = Array(arguments[..<separator])
        if let first = response.first, let last = response.last, matches(first, "("), matches(last, ")") {
            response = Array(response.dropFirst().dropLast())
        }
        let responses = try expandColumns(response).map { try column($0, in: sheet) }
        let groupTokens = separator < arguments.endIndex ? Array(arguments.dropFirst(separator + 1)) : []
        guard !responses.isEmpty, responses.allSatisfy({ $0.kind != .text }),
              separator == arguments.endIndex || !groupTokens.isEmpty else {
            throw SigmaError.invalid("Для \(verb.rawValue) укажите числовые столбцы или даты и при необходимости группы после *.")
        }
        var factors = try expandColumns(groupTokens).map { try column($0, in: sheet) }
        var by: [Column] = []
        var frequencies: [Column] = []
        var options = CategoryPlots.Options()
        let dots = verb == .dotPlot
        var rowFilter: String?
        var seen = Set<String>()
        let flags = ["OVERLAY", "NOMISS", "MEAN", "CMEAN", "NODTITLE", "VFIRST", "VLAST"]
        let dotKeys = ["STACK", "NODOTFOOTNOTE", "CUTPOINT", "MIDPOINT", "NINTERVAL", "INCLUDE", "EXCLUDE", "ROWS", "WHERE", "GSAVE", "RESOLUTION", "EMF"] + Format.allCases.map(\.rawValue)
        let keys = (dots ? dotKeys : []) + flags + ["RC", "MARGIN", "JITTER", "NOJITTER", "GROUP", "FREQUENCY", "PANEL", "SEPARATE", "SAME", "TITLE", "AXLABEL"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(verb.rawValue).")
            guard !clause.tokens[0].quoted, let key = keys.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  ["PANEL", "AXLABEL"].contains(key) || seen.insert(key).inserted else { throw error }
            guard rowFilter == nil || ["ROWS", "WHERE"].contains(key) else { throw error }
            if flags.contains(key), !args.isEmpty { throw error }
            if let selected = GraphExport.FileFormat(command: key) {
                guard args.isEmpty, format == nil else { throw error }
                format = selected
                continue
            }
            switch key {
            case "GSAVE":
                if args.isEmpty { file = "Minitab" }
                else {
                    guard args.count == 1 else { throw error }
                    if args[0].quoted { file = args[0].value }
                    else if let id = try SessionCalculator.constantID(args[0]) { file = sheet.constants?[id]?.text }
                    guard let file, !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw error }
                }
            case "RESOLUTION":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet),
                      (36...600).contains(value) else { throw error }
                dpi = value
            case "VFIRST", "VLAST", "RC", "MARGIN":
                try setPanelLayout(&options.panelLayout, key: key, args: args, sheet: sheet, error: error)
            case "JITTER", "NOJITTER":
                guard verb == .individualPlot else { throw error }
                if key == "NOJITTER" {
                    guard args.isEmpty else { throw error }
                    options.jitter = .init(x: 0, y: 0)
                } else if args.isEmpty {
                    options.jitter = nil
                } else {
                    guard args.count == 2, let x = try scalarArgument(args[0], sheet: sheet),
                          let y = try scalarArgument(args[1], sheet: sheet),
                          (0...1).contains(x), (0...1).contains(y) else { throw error }
                    options.jitter = .init(x: x, y: y)
                }
            case "GROUP":
                guard factors.isEmpty, !args.isEmpty else { throw error }
                factors = try expandColumns(args).map { try column($0, in: sheet) }
            case "FREQUENCY":
                frequencies = try expandColumns(args).map { try column($0, in: sheet) }
                guard (frequencies.count == 1 || frequencies.count == responses.count),
                      frequencies.allSatisfy({ $0.kind == .numeric }) else { throw error }
            case "PANEL", "SEPARATE":
                if args.isEmpty {
                    if key == "PANEL" { options.layout = .panels }
                } else {
                    guard by.isEmpty else { throw error }
                    by = try expandColumns(args).map { try column($0, in: sheet) }
                }
                if key == "SEPARATE" { options.splitBy = true }
            case "STACK":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), [1, 2].contains(value) else { throw error }
                options.dot.stack = Int(value)
            case "NODOTFOOTNOTE":
                guard args.isEmpty else { throw error }
                options.dot.hideFootnote = true
            case "CUTPOINT", "MIDPOINT":
                guard !seen.contains(key == "CUTPOINT" ? "MIDPOINT" : "CUTPOINT") else { throw error }
                options.dot.cutpointLabels = key == "CUTPOINT"
                if args.isEmpty {
                    if case .intervals(let counts, _) = options.dot.bins {
                        options.dot.bins = .intervals(counts, cutpointTicks: key == "CUTPOINT")
                    }
                    continue
                }
                guard !seen.contains("NINTERVAL") else { throw error }
                let values = try binLocations(args, sheet: sheet, invalid: error)
                options.dot.bins = key == "CUTPOINT" ? .cutpoints(values) : .midpoints(values)
            case "NINTERVAL":
                guard case .automatic = options.dot.bins, (1...2).contains(args.count) else { throw error }
                let counts = try args.map { try seriesInteger($0, sheet: sheet) }
                guard let first = counts.first, let last = counts.last,
                      (2...1000).contains(first), (first...1000).contains(last) else { throw error }
                options.dot.bins = .intervals(first...last, cutpointTicks: seen.contains("CUTPOINT"))
            case "INCLUDE", "EXCLUDE":
                guard args.isEmpty, options.filterRows == nil else { throw error }
                rowFilter = key
                options.excludeRows = key == "EXCLUDE"
            case "ROWS", "WHERE":
                guard rowFilter != nil, !args.isEmpty, let length = responses.map(\.dataRowCount).max() else { throw error }
                if key == "WHERE" {
                    guard args.count == 1, args[0].quoted else { throw error }
                    let values = try SessionCalculator.evaluateFormula(args[0].value, in: sheet, cancellation: cancellation)
                    guard values.kind == .numeric else { throw error }
                    options.filterRows = Set((0..<length).compactMap { (values.element(at: $0).number ?? 0) != 0 ? $0 + 1 : nil })
                } else {
                    options.filterRows = try plotRows(args, length: length, in: sheet, invalid: error)
                }
                rowFilter = nil
            case "OVERLAY": options.layout = .overlay
            case "NOMISS": options.omitMissing = true
            case "MEAN", "CMEAN":
                guard !dots else { throw error }
                if key == "MEAN" { options.mean = true } else { options.connectMeans = true }
            case "NODTITLE": options.title = ""
            case "SAME":
                guard args.count == 1, try scalarArgument(args[0], sheet: sheet) == (dots ? 1 : 2),
                      dots ? responses.allSatisfy({ $0.kind == responses.first?.kind }) : responses.allSatisfy({ $0.kind == .numeric }) else { throw error }
                options.sameY = true
            case "TITLE":
                guard args.count == 1, args[0].quoted else { throw error }
                options.title = args[0].value
            case "AXLABEL":
                guard args.count == 2, args[1].quoted, let axis = try scalarArgument(args[0], sheet: sheet),
                      [1, 2].contains(axis) else { throw error }
                if axis == (dots ? 2 : 1) { options.categoryAxis = args[1].value } else { options.valueAxis = args[1].value }
            default: throw error
            }
        }
        guard rowFilter == nil else { throw SigmaError.invalid("После INCLUDE или EXCLUDE задайте ROWS или WHERE.") }
        let all = responses + factors + by
        guard factors.count <= 4, by.count <= 4, Set(all.map(\.id)).count == all.count,
              !options.splitBy || !by.isEmpty else {
            throw SigmaError.invalid("Укажите отдельные столбцы для измерений, групп и панелей. Для SEPARATE нужны столбцы панелей.")
        }
        try validatePanelLayout(options.panelLayout, byVariable: options.layout == .panels && responses.count > 1,
                                byCategory: !by.isEmpty && !options.splitBy)
        let kind: CategoryPlots.Kind = dots ? .dot : (verb == .boxplot ? .boxplot : .individual)
        let outerStackGroups = options.dot.stack > 0 ? Array(factors.dropLast()) : []
        let laneGroups = outerStackGroups.isEmpty ? factors : Array(factors.suffix(1))
        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty {
                format = GraphExport.FileFormat(suffix: suffix)
            }
            guard suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Согласуйте расширение файла GSAVE с форматом графика.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Для формата или разрешения графика укажите GSAVE.")
        }
        let report = try CategoryPlots.report(kind, responses: responses, factors: laneGroups,
                                        by: by + outerStackGroups, frequencies: frequencies, options: options, source: sheet, command: command.text.components(separatedBy: .newlines),
                                        cancellation: cancellation)
        let export = file.map { GraphExport(path: $0, plot: .dotPlot(report, format: format ?? .raster(.png), dpi: dpi)) }
        return (report, export)
    }

    private static func intervalPlot(_ command: Command, arguments: [Token], sheet: Worksheet,
                                      cancellation: () throws -> Void) throws -> AnalysisRun {
        func matches(_ token: Token, _ symbol: String) -> Bool { !token.quoted && token.value == symbol }
        let separator = arguments.firstIndex { matches($0, "*") } ?? arguments.endIndex
        var response = Array(arguments[..<separator])
        if let first = response.first, let last = response.last, matches(first, "("), matches(last, ")") {
            response = Array(response.dropFirst().dropLast())
        }
        let responses = try expandColumns(response).map { try column($0, in: sheet) }
        let groupTokens = separator < arguments.endIndex ? Array(arguments.dropFirst(separator + 1)) : []
        guard !responses.isEmpty, Set(responses.map(\.id)).count == responses.count,
              responses.allSatisfy({ $0.kind != .text }), separator == arguments.endIndex || !groupTokens.isEmpty else {
            throw SigmaError.invalid("Для INTPLOT укажите числовые столбцы или даты и при необходимости столбцы групп после *.")
        }
        var factors = try expandColumns(groupTokens).map { try column($0, in: sheet) }
        var by: [Column] = []
        var frequencies: [Column] = []
        var options = IntervalPlot.Options()
        var seen = Set<String>()
        let flags = ["INTBAR", "POOL", "NOPOOL", "BONFERRONI", "NOBONFERRONI", "NOMISS", "NOEMPTY", "NODTITLE", "OVERLAY",
                     "VFIRST", "VLAST"]
        let supported = flags + ["CIBAR", "ERRBAR", "SIDE", "GROUP", "FREQUENCY", "TITLE", "AXLABEL", "REFERENCE",
                                 "PANEL", "SEPARATE", "SAME", "RC", "MARGIN"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для INTPLOT.")
            guard !clause.tokens[0].quoted,
                  let key = supported.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }) else { throw error }
            if !["CIBAR", "ERRBAR", "POOL", "NOPOOL", "BONFERRONI", "NOBONFERRONI", "AXLABEL", "PANEL"].contains(key),
               !seen.insert(key).inserted { throw error }
            if flags.contains(key) { guard args.isEmpty else { throw error } }
            switch key {
            case "CIBAR", "ERRBAR":
                guard args.count <= 1 else { throw error }
                let fallback = key == "CIBAR" ? 95.0 : 1.0
                let value: Double
                if let first = args.first {
                    guard let amount = try scalarArgument(first, sheet: sheet) else { throw error }
                    value = amount
                } else { value = fallback }
                options.bars = key == "ERRBAR" ? .standardError(value) : .confidence(value >= 1 ? value / 100 : value)
            case "SIDE":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet),
                      [-1, 0, 1].contains(value) else { throw error }
                options.side = Int(value)
            case "GROUP":
                guard factors.isEmpty, !args.isEmpty else { throw error }
                factors = try expandColumns(args).map { try column($0, in: sheet) }
            case "OVERLAY":
                options.layout = .overlay
            case "PANEL", "SEPARATE":
                if !args.isEmpty {
                    guard by.isEmpty else { throw error }
                    by = try expandColumns(args).map { try column($0, in: sheet) }
                    guard !by.isEmpty else { throw error }
                } else if key == "PANEL" {
                    options.layout = .panels
                }
                if key == "SEPARATE" { options.splitBy = true }
            case "VFIRST", "VLAST", "RC", "MARGIN":
                try setPanelLayout(&options.panelLayout, key: key, args: args, sheet: sheet, error: error)
            case "SAME":
                guard args.count == 1, try scalarArgument(args[0], sheet: sheet) == 2,
                      responses.allSatisfy({ $0.kind == .numeric }) else { throw error }
                options.sameY = true
            case "FREQUENCY":
                frequencies = try expandColumns(args).map { try column($0, in: sheet) }
                guard (frequencies.count == 1 || frequencies.count == responses.count),
                      frequencies.allSatisfy({ $0.kind == .numeric }) else { throw error }
            case "AXLABEL":
                guard args.count == 2, let axis = try scalarArgument(args[0], sheet: sheet), [1, 2].contains(axis) else { throw error }
                let label: String
                if args[1].quoted { label = args[1].value }
                else {
                    let source = try column(args[1], in: sheet)
                    guard source.dataRowCount == 1, let item = source.values.first, item != .missing else { throw error }
                    label = source.displayText(for: item)
                }
                if axis == 1 { options.categoryAxis = label } else { options.valueAxis = label }
            case "TITLE":
                guard args.count == 1, args[0].quoted else { throw error }
                options.title = args[0].value
            case "REFERENCE":
                guard args.count == 2, try scalarArgument(args[0], sheet: sheet) == 2,
                      let value = try scalarArgument(args[1], sheet: sheet), value.isFinite else { throw error }
                options.reference = value
            case "POOL", "NOPOOL": options.pooled = key == "POOL"
            case "BONFERRONI", "NOBONFERRONI": options.bonferroni = key == "BONFERRONI"
            case "NOMISS": options.omitMissing = true
            case "NODTITLE": options.title = ""
            default: break
            }
        }
        let grouping = factors + by
        guard factors.count <= 4, Set(grouping.map(\.id)).count == grouping.count, !options.splitBy || !by.isEmpty else {
            throw SigmaError.invalid("Укажите до четырёх факторов, отдельные столбцы панелей и столбцы для SEPARATE.")
        }
        try validatePanelLayout(options.panelLayout, byVariable: options.layout == .panels && responses.count > 1,
                                byCategory: !by.isEmpty && !options.splitBy)
        return try IntervalPlot.report(responses, factors: factors, by: by, frequencies: frequencies, sheet: sheet,
                                       command: command.text.components(separatedBy: .newlines),
                                       options: options, cancellation: cancellation)
    }

    private static func histogramReports(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let columns = try expandColumns(Array(command.main.tokens.dropFirst())).map { try column($0, in: sheet) }
        guard !columns.isEmpty, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Для HISTOGRAM укажите один или несколько числовых столбцов.")
        }
        var groups: [Column] = []
        var binning: HistogramAnalysis.Binning = .automatic
        var fitGroups: [Column]?, barGroups: [Column]?
        var mean: Double?, deviation: Double?
        var omitMissingGroups = false
        var seen = Set<String>()
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = Array(line.tokens.dropFirst())
            let words = ["SEPARATE", "CUTPOINT", "IGRAPH", "NODTITLE", "BAR", "YFREQUENCY", "NOMISS",
                         "DENSITY", "DISTRIBUTION", "NORMAL", "HPARAMETERS"]
            let invalid = AtLine(number: line.number, detail: "Проверьте подкоманду \(line.verb) для HISTOGRAM.")
            guard !line.tokens[0].quoted,
                  let word = words.first(where: { $0 == line.verb || $0.prefix(4) == line.verb }),
                  seen.insert(word).inserted else { throw invalid }
            switch word {
            case "DISTRIBUTION", "BAR":
                let selected = try expandColumns(args).map { try column($0, in: sheet) }
                guard selected.count <= 3, Set(selected.map(\.id)).count == selected.count else { throw invalid }
                if word == "DISTRIBUTION" { fitGroups = selected } else { barGroups = selected }
            case "NORMAL":
                guard fitGroups != nil, args.isEmpty else { throw invalid }
            case "HPARAMETERS":
                guard fitGroups != nil, args.count == 2 else { throw invalid }
                func parameter(_ token: Token) throws -> Double? {
                    if token.value == "*" { return nil }
                    guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
                    return value
                }
                mean = try parameter(args[0])
                deviation = try parameter(args[1])
            case "SEPARATE":
                groups = try expandColumns(args).map { try column($0, in: sheet) }
                guard (1...3).contains(groups.count), Set(groups.map(\.id)).count == groups.count else { throw invalid }
            case "CUTPOINT":
                guard (1...1_001).contains(args.count) else { throw invalid }
                if args.count == 1, (args[0].quoted || !args[0].value.contains(":")),
                   try scalarArgument(args[0], sheet: sheet) == nil {
                    let source = try column(args[0], in: sheet)
                    guard source.kind == .numeric else { throw invalid }
                    binning = .column(source)
                } else {
                    let values = try binLocations(args, sheet: sheet, invalid: invalid)
                    binning = .boundaries(values)
                }
            default:
                guard args.isEmpty else { throw invalid }
                if word == "NOMISS" { omitMissingGroups = true }
            }
        }
        var fit: HistogramAnalysis.NormalFit?
        if let fitGroups {
            guard groups.isEmpty, !seen.contains("YFREQUENCY"),
                  barGroups == nil || barGroups?.map(\.id) == fitGroups.map(\.id) else {
                throw SigmaError.invalid("Для нормальной плотности укажите одинаковые группы в BAR и DISTRIBUTION и шкалу DENSITY.")
            }
            groups = fitGroups
            fit = .init(mean: mean, deviation: deviation, showsBars: barGroups != nil)
        } else if seen.contains("DENSITY") || barGroups?.isEmpty == false {
            throw SigmaError.invalid("Для плотности с группами укажите DISTRIBUTION.")
        }
        return try HistogramAnalysis.reports(in: sheet, columns: columns, groups: groups, binning: binning,
                                             omitMissingGroups: omitMissingGroups, normalFit: fit, cancellation: cancellation)
    }

    private static func heatmap(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        guard command.main.tokens.count <= 2 else { throw SigmaError.invalid("HMAP принимает один столбец измерений.") }
        let response = try command.main.tokens.dropFirst().first.map { try column($0, in: sheet) }
        var rows: Column?, columns: Column?, statistic: HeatmapAnalysis.Statistic?, center: Double?
        var seen = Set<String>()
        for item in command.subcommands where !item.tokens.isEmpty {
            guard seen.insert(item.verb).inserted else { throw SigmaError.invalid("Подкоманда \(item.verb) повторяется.") }
            let args = item.tokens.dropFirst()
            switch item.verb {
            case "RVARIABLE", "CVARIABLE":
                guard args.count == 1, let token = args.first else {
                    throw SigmaError.invalid("Укажите ровно один столбец для \(item.verb).")
                }
                let selected = try column(token, in: sheet)
                if item.verb == "RVARIABLE" { rows = selected } else { columns = selected }
            case "GRADIENT":
                guard args.isEmpty else { throw SigmaError.invalid("GRADIENT выполняется без аргументов.") }
            case "DIVERGING":
                guard args.count <= 1 else { throw SigmaError.invalid("Укажите одно значение центра для DIVERGING.") }
                if let token = args.first {
                    guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else {
                        throw SigmaError.invalid("Центр DIVERGING должен быть конечным числом.")
                    }
                    center = value
                }
            default:
                guard args.isEmpty, statistic == nil, let option = HeatmapAnalysis.Statistic(rawValue: item.verb) else {
                    throw SigmaError.invalid("Неподдерживаемая подкоманда HMAP «\(item.verb)».")
                }
                statistic = option
            }
        }
        guard let rows, let columns, let statistic else {
            throw SigmaError.invalid("Для HMAP задайте показатель, RVARIABLE и CVARIABLE.")
        }
        return try HeatmapAnalysis.report(in: sheet, rows: rows, columns: columns, response: response,
                                           statistic: statistic, center: center, cancellation: cancellation)
    }

    private static func linePlot(_ command: Command, sheet: Worksheet, cancellation: () throws -> Void)
        throws -> ([AnalysisRun], [GraphExport]) {
        let args = Array(command.main.tokens.dropFirst())
        let invalid = SigmaError.invalid("Укажите LPLOT F(C…C)*C для функции или LPLOT (C…C)*C для готовых рядов.")
        guard !args.isEmpty else { throw invalid }
        func symbol(_ token: Token, _ value: String) -> Bool { !token.quoted && token.value == value }
        let open = args.firstIndex { symbol($0, "(") }
        let close = args.firstIndex { symbol($0, ")") }
        let function: String?
        let responseArgs: [Token]
        var x: Column?
        if let open, let close {
            guard open <= 1, close > open + 1, close + 3 == args.count, symbol(args[close + 1], "*"),
                  open == 0 || !args[0].quoted else { throw invalid }
            function = open == 0 ? nil : args[0].value.uppercased()
            responseArgs = Array(args[(open + 1)..<close])
            x = try column(args[close + 2], in: sheet)
        } else {
            guard open == nil, close == nil else { throw invalid }
            function = nil
            responseArgs = args
        }
        let responses = try expandColumns(responseArgs).map { try column($0, in: sheet) }
        let length = responses.map(\.dataRowCount).max() ?? 0
        var options = LinePlot.Options()
        var include: Bool?, display = false
        var percentile: Double?, between: ClosedRange<Double>?, equal: Set<Cell>?
        var seen = Set<String>()
        var path: String?
        let keys = ["GROUP", "FREQUENCY", "PANEL", "SEPARATE", "LABEL", "OVERLAY", "SUMMARIZED", "ROWSERIES",
                    "PERCENT", "SLEVEL", "CONNECT", "SYMBOL", "PTILE", "PBETWEEN", "PEQUAL",
                    "NOMISS", "NOEMPTY", "INCLUDE", "EXCLUDE", "ROWS", "WHERE",
                    "REFERENCE", "AXLABEL", "MGRID", "NOGRID", "NOMGRID", "LEGEND", "NOLEGEND",
                    "NOFRAME", "TITLE", "SUBTITLE", "FOOTNOTE", "WTITLE", "GSAVE", "PNGC"]
        for line in command.subcommands where !line.tokens.isEmpty {
            try cancellation()
            let tokens = Array(line.tokens.dropFirst())
            let error = AtLine(number: line.number, detail: "Проверьте подкоманду \(line.verb) для LPLOT.")
            guard !line.tokens[0].quoted,
                  let key = keys.first(where: { $0 == line.verb }) ?? keys.first(where: { $0.prefix(4) == line.verb }),
                  ["REFERENCE", "AXLABEL"].contains(key) || seen.insert(key).inserted else { throw error }
            func number(_ token: Token) throws -> Double {
                guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw error }
                return value
            }
            switch key {
            case "GROUP", "FREQUENCY", "PANEL", "SEPARATE", "LABEL":
                guard tokens.count == 1 else { throw error }
                let input = try column(tokens[0], in: sheet)
                switch key {
                case "GROUP": options.group = input
                case "FREQUENCY":
                    guard input.kind == .numeric else { throw error }
                    options.frequency = input
                case "LABEL":
                    guard x == nil else { throw error }
                    x = input
                default:
                    guard options.panel == nil else { throw error }
                    options.panel = input
                }
            case "TITLE", "SUBTITLE", "FOOTNOTE", "WTITLE":
                guard tokens.count == 1, tokens[0].quoted else { throw error }
                let title = tokens[0].value
                switch key {
                case "TITLE": options.graph.title = title
                case "SUBTITLE": options.graph.subtitle = title
                case "FOOTNOTE": options.graph.footnote = title
                default: options.graph.windowTitle = title
                }
            case "AXLABEL", "REFERENCE", "MGRID", "NOGRID", "NOMGRID":
                if key == "AXLABEL" {
                    guard tokens.count == 2, tokens[1].quoted else { throw error }
                    switch try number(tokens[0]) {
                    case 1: options.graph.xTitle = tokens[1].value
                    case 2: options.graph.yTitle = tokens[1].value
                    default: throw error
                    }
                } else if key == "REFERENCE" {
                    guard tokens.count >= 2 else { throw error }
                    let values = try tokens.dropFirst().map(number)
                    switch try number(tokens[0]) {
                    case 1: options.graph.xReferences += values
                    case 2: options.graph.yReferences += values
                    default: throw error
                    }
                } else {
                    let axes = try tokens.map(number)
                    guard axes.allSatisfy({ [1, 2].contains($0) }) else { throw error }
                    if axes.isEmpty || axes.contains(1) { options.graph.xGrid = key == "MGRID" }
                    if axes.isEmpty || axes.contains(2) { options.graph.yGrid = key == "MGRID" }
                }
            case "ROWS", "WHERE":
                guard let mode = include, !tokens.isEmpty, options.subset == nil else { throw error }
                let rows: Set<Int>
                if key == "WHERE" {
                    guard tokens.count == 1, tokens[0].quoted else { throw error }
                    let calculated = try SessionCalculator.evaluateFormula(tokens[0].value, in: sheet, cancellation: cancellation)
                    guard calculated.kind == .numeric else { throw error }
                    rows = Set((0..<length).compactMap { (calculated.element(at: $0).number ?? 0) == 0 ? nil : $0 + 1 })
                } else {
                    rows = try plotRows(tokens, length: length, in: sheet, invalid: error)
                }
                options.subset = .init(include: mode, rows: rows)
                include = nil
            case "PTILE", "PBETWEEN", "SLEVEL":
                let numbers = try tokens.map(number)
                switch key {
                case "PTILE":
                    guard numbers.count == 1, (0...100).contains(numbers[0]) else { throw error }
                    percentile = numbers[0]
                case "PBETWEEN":
                    guard numbers.count == 2, numbers[0] <= numbers[1] else { throw error }
                    between = numbers[0]...numbers[1]
                default:
                    guard numbers == [1] else { throw error }
                    options.percentWithinX = true
                }
            case "PEQUAL":
                guard !tokens.isEmpty else { throw error }
                equal = Set(try tokens.map { $0.quoted ? .text($0.value) : .number(try number($0)) })
            case "GSAVE":
                guard tokens.count == 1, tokens[0].quoted, !tokens[0].value.trimmingCharacters(in: .whitespaces).isEmpty,
                      ["", "png"].contains((tokens[0].value as NSString).pathExtension.lowercased()) else { throw error }
                path = tokens[0].value
            default:
                guard tokens.isEmpty else { throw error }
                switch key {
                case "CONNECT", "SYMBOL":
                    if !display {
                        options.graph.connect = false
                        options.graph.symbols = false
                        display = true
                    }
                    if key == "CONNECT" { options.graph.connect = true } else { options.graph.symbols = true }
                case "INCLUDE", "EXCLUDE":
                    guard include == nil, options.subset == nil else { throw error }
                    include = key == "INCLUDE"
                case "OVERLAY": options.overlay = true
                case "ROWSERIES": options.rowSeries = true
                case "PERCENT": options.percent = true
                case "NOMISS": options.omitMissing = true
                case "NOEMPTY": options.omitEmpty = true
                case "NOFRAME": options.graph.showFrame = false
                case "LEGEND", "NOLEGEND": options.graph.showLegend = key == "LEGEND"
                default: break
                }
            }
        }
        let summary: LinePlot.Summary?
        switch function {
        case nil: summary = nil
        case "PERCENTILE", "PERC": summary = percentile.map(LinePlot.Summary.percentile)
        case "PBETWEEN", "PBET": summary = between.map(LinePlot.Summary.between)
        case "PEQUAL", "PEQU": summary = equal.map(LinePlot.Summary.equal)
        case let name?:
            let aliases: [String: ColumnStatistic] = ["NMISSING": .missing, "MISS": .missing, "MIN": .minimum, "MAX": .maximum]
            summary = (ColumnStatistic(rawValue: name) ?? aliases[name]
                ?? ColumnStatistic.allCases.first { $0.rawValue.prefix(4) == name }).map(LinePlot.Summary.statistic)
        }
        guard include == nil, (function == nil || summary != nil),
              (summary == nil || x != nil && !options.rowSeries && !seen.contains("SUMMARIZED")),
              (summary != nil || options.group == nil && options.frequency == nil && !options.percent),
              (percentile == nil || function == "PERCENTILE" || function == "PERC"),
              (between == nil || function == "PBETWEEN" || function == "PBET"),
              (equal == nil || function == "PEQUAL" || function == "PEQU"),
              !seen.contains("PNGC") || path != nil else { throw invalid }
        let reports = try LinePlot.reports(in: sheet, responses: responses, x: x, summary: summary,
                                           options: options, command: command.text, cancellation: cancellation)
        let exports: [GraphExport] = path.map { file in
            let source = file as NSString
            let folder = source.deletingLastPathComponent as NSString
            let stem = (source.lastPathComponent as NSString).deletingPathExtension.prefix(5)
            return reports.enumerated().compactMap { index, report -> GraphExport? in
                guard let plot = report.timeSeriesPlot else { return nil }
                let destination = reports.count == 1 ? file
                    : folder.appendingPathComponent(String(stem) + String(format: "%03d", index + 1) + ".png")
                return GraphExport(path: destination, plot: .timeSeries(plot))
            }
        } ?? []
        return (reports, exports)
    }

    private static func timeSeriesPlot(_ command: Command, area: Bool, in sheet: inout Worksheet,
                                       cancellation: () throws -> Void)
        throws -> (TimeSeriesPlot.Result, String?, String?, [String]?) {
        enum Block { case smoother, scale, secondaryAttribute, areaStyle }
        var block: Block?
        var lowess: [PlotSmoother] = []
        var secondaryIDs: [String]?
        var secondaryTitle: String?
        var secondaryReferences: [Double] = []
        let series = try expandColumns(Array(command.main.tokens.dropFirst())).map { try column($0, in: sheet) }
        let length = series.map(\.dataRowCount).max() ?? 0
        var options = TimeSeriesPlot.Options()
        if area {
            options.area = .init()
            options.title = TimeSeriesPlot.areaTitle
            options.layout = .overlay
            options.connect = false
            options.symbols = false
        }
        var axis = TimeScaleClauses()
        var used = Set<String>()
        var grouping: [Column] = [], facets: [Column] = []
        var subset: TimeSeriesPlot.Subset?
        var include: Bool?
        var specifiedDisplay = false
        var path: String?
        let flags = ["GAPS", "NOMISS", "SAME", "LEGEND", "NOLEGEND", "NOFRAME",
                     "MGRID", "NOGRID", "NOMGRID", "INCLUDE", "EXCLUDE"]
        let keywords = flags + ["PANEL", "SEPARATE", "ROWS", "WHERE", "TITLE", "SUBTITLE", "FOOTNOTE",
                                "AXLABEL", "REFERENCE", "WTITLE", "GSAVE", "PNGC", "SCALE"]
            + (area ? ["ORDER", "AREA", "COLOR", "ECOLOR", "ESIZE", "MIN", "MAX", "NOEMPTY"]
                : ["OVERLAY", "GROUP", "CONNECT", "SYMBOL", "PROJECT", "LOWESS", "F", "NSTEPS", "FITS", "RESIDUALS", "SECSCALE"])
        let repeatable = ["REFERENCE", "AXLABEL", "MGRID", "NOGRID", "NOMGRID", "INCLUDE", "EXCLUDE", "ROWS", "WHERE",
                          "LOWESS", "F", "NSTEPS", "FITS", "RESIDUALS", "SCALE", "SECSCALE"]
        let lines = command.subcommands.filter { !$0.tokens.isEmpty }
        for (index, line) in lines.enumerated() {
            try cancellation()
            let context = block
            block = nil
            let next = lines.dropFirst(index + 1).first
            let onSecondary = next?.tokens.count == 1 && ["SECSCALE", "SECS"].contains(next?.verb ?? "")
            let invalid = AtLine(number: line.number, detail: "Проверьте подкоманду \(line.verb) для \(area ? "ARGRAPH" : "TSPLOT").")
            guard !line.tokens[0].quoted else { throw invalid }
            if try axis.read(line, in: sheet, invalid: invalid) { continue }
            guard let key = keywords.first(where: { $0 == line.verb || $0.prefix(4) == line.verb }),
                  repeatable.contains(key) || used.insert(key).inserted else { throw invalid }
            let args = Array(line.tokens.dropFirst())
            switch key {
            case "TITLE", "SUBTITLE", "FOOTNOTE", "WTITLE":
                guard args.count == 1, args[0].quoted else { throw invalid }
                switch key {
                case "TITLE": options.title = args[0].value
                case "SUBTITLE": options.subtitle = args[0].value
                case "FOOTNOTE": options.footnote = args[0].value
                default: options.windowTitle = args[0].value
                }
            case "SCALE":
                guard args.count == 1, try seriesInteger(args[0], sheet: sheet) == 2 else { throw invalid }
                block = .scale
            case "MIN", "MAX":
                guard context == .scale, args.count == 1,
                      let value = try scalarArgument(args[0], sheet: sheet), value.isFinite else { throw invalid }
                if key == "MIN" { options.area?.lowerY = value }
                else { options.area?.upperY = value }
                block = .scale
            case "ORDER", "AREA", "NOEMPTY":
                guard args.isEmpty else { throw invalid }
                if key == "ORDER" { options.area?.orderByVariation = true }
                else if key == "AREA" { block = .areaStyle }
            case "COLOR", "ECOLOR", "ESIZE":
                guard context == .areaStyle, !args.isEmpty else { throw invalid }
                let values: [Double]
                if args.count == 1, try scalarArgument(args[0], sheet: sheet) == nil {
                    let column = try column(args[0], in: sheet)
                    let numbers = column.sampleNumbers
                    values = numbers.compactMap { $0 }
                    guard column.kind == .numeric, numbers.count == values.count else { throw invalid }
                } else {
                    values = try args.map {
                        guard let value = try scalarArgument($0, sheet: sheet) else { throw invalid }
                        return value
                    }
                }
                guard (1...series.count).contains(values.count), values.allSatisfy(\.isFinite) else { throw invalid }
                if key == "ESIZE" {
                    guard values.allSatisfy({ $0 > 0 }) else { throw invalid }
                    options.area?.edgeWidths = values
                } else {
                    let colors = values.compactMap(Int.init(exactly:))
                    guard colors.count == values.count, colors.allSatisfy(BubblePlot.validColor) else { throw invalid }
                    if key == "COLOR" { options.area?.fillColors = colors }
                    else { options.area?.edgeColors = colors }
                }
                block = .areaStyle
            case "SECSCALE":
                if args.isEmpty {
                    guard context == .secondaryAttribute else { throw invalid }
                } else {
                    guard context == .scale, secondaryIDs == nil else { throw invalid }
                    secondaryIDs = try expandColumns(args).map { try column($0, in: sheet).id }
                }
            case "LOWESS":
                let groups = try expandColumns(args).map { try column($0, in: sheet) }
                guard groups.count <= 3, lowess.count < 16 else { throw invalid }
                lowess.append(PlotSmoother(grouping: groups))
                block = .smoother
            case "F", "NSTEPS", "FITS", "RESIDUALS":
                guard context == .smoother, let index = lowess.indices.last, lowess[index].used.insert(key).inserted else { throw invalid }
                switch key {
                case "F":
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), (0...1).contains(value) else { throw invalid }
                    lowess[index].options.fraction = value
                case "NSTEPS":
                    guard args.count == 1 else { throw invalid }
                    let value = try seriesInteger(args[0], sheet: sheet)
                    guard (0...10).contains(value) else { throw invalid }
                    lowess[index].options.steps = value
                default:
                    let targets = try expandColumns(args)
                    guard !targets.isEmpty, targets.count == series.count,
                          let outcome = TimeSeriesPlot.SmoothOutput(rawValue: key) else { throw invalid }
                    lowess[index].writes.append((outcome, targets))
                }
                block = .smoother
            case "AXLABEL":
                guard args.count == 2, let side = try scalarArgument(args[0], sheet: sheet), [1, 2].contains(side) else { throw invalid }
                let label = args[1].quoted ? args[1].value : try column(args[1], in: sheet).name
                if onSecondary {
                    guard side == 2 else { throw invalid }
                    secondaryTitle = label
                    block = .secondaryAttribute
                } else if side == 1 {
                    options.xTitle = label
                } else {
                    options.yTitle = label
                }
            case "REFERENCE":
                guard args.count >= 2, let side = try scalarArgument(args[0], sheet: sheet), [1, 2].contains(side) else { throw invalid }
                var positions: [Double] = []
                for token in args.dropFirst() {
                    if let number = try scalarArgument(token, sheet: sheet) { positions.append(number) }
                    else { positions += try column(token, in: sheet).sampleNumbers.compactMap { $0 } }
                    guard positions.count <= 2_048 else { throw invalid }
                }
                if onSecondary {
                    guard side == 2 else { throw invalid }
                    secondaryReferences += positions
                    block = .secondaryAttribute
                } else if side == 1 {
                    options.xReferences += positions
                } else {
                    options.yReferences += positions
                }
            case "PANEL", "SEPARATE":
                if args.isEmpty {
                    if key == "PANEL", !area { options.layout = .panels }
                } else {
                    facets = try expandColumns(args).map { try column($0, in: sheet) }
                }
                if area, key == "SEPARATE" { options.area?.separatePanels = true }
            case "OVERLAY":
                guard args.isEmpty else { throw invalid }
                options.layout = .overlay
            case "GROUP", "CONNECT", "SYMBOL", "PROJECT":
                let groups = try expandColumns(args).map { try column($0, in: sheet) }
                if !groups.isEmpty {
                    guard grouping.isEmpty || grouping.map(\.id) == groups.map(\.id) else { throw invalid }
                    grouping = groups
                }
                if key == "GROUP" {
                    guard !groups.isEmpty else { throw invalid }
                } else {
                    if !specifiedDisplay {
                        options.connect = false
                        options.symbols = false
                        specifiedDisplay = true
                    }
                    switch key {
                    case "CONNECT": options.connect = true
                    case "SYMBOL": options.symbols = true
                    default: options.project = true
                    }
                }
            case "INCLUDE", "EXCLUDE":
                guard args.isEmpty, include == nil else { throw invalid }
                include = key == "INCLUDE"
            case "ROWS", "WHERE":
                guard let mode = include, !args.isEmpty else { throw invalid }
                let rows: Set<Int>
                if key == "WHERE" {
                    guard args.count == 1, args[0].quoted else { throw invalid }
                    let values = try SessionCalculator.evaluateFormula(args[0].value, in: sheet, cancellation: cancellation)
                    guard values.kind == .numeric else { throw invalid }
                    rows = Set((0..<length).compactMap { (values.element(at: $0).number ?? 0) != 0 ? $0 + 1 : nil })
                } else {
                    rows = try plotRows(args, length: length, in: sheet, invalid: invalid)
                }
                subset = .init(include: mode, rows: rows)
                include = nil
            case "GAPS", "NOMISS", "NOFRAME", "LEGEND", "NOLEGEND", "PNGC":
                guard args.isEmpty else { throw invalid }
                switch key {
                case "GAPS": options.preserveGaps = true
                case "NOMISS": options.omitMissingGroups = true
                case "NOFRAME": options.showFrame = false
                case "LEGEND": options.showLegend = true
                case "NOLEGEND": options.showLegend = false
                default: break
                }
            case "SAME":
                guard args.count == 1, try seriesInteger(args[0], sheet: sheet) == 2 else { throw invalid }
                options.commonY = true
            case "MGRID", "NOGRID", "NOMGRID":
                let numbers = try args.map { try seriesInteger($0, sheet: sheet) }
                guard numbers.allSatisfy({ [1, 2].contains($0) }) else { throw invalid }
                if numbers.isEmpty || numbers.contains(1) { options.xGrid = key == "MGRID" }
                if numbers.isEmpty || numbers.contains(2) { options.yGrid = key == "MGRID" }
            case "GSAVE":
                guard args.count == 1 else { throw invalid }
                let value: String
                if args[0].quoted { value = args[0].value }
                else if let id = try SessionCalculator.constantID(args[0]), let text = sheet.constants?[id]?.text { value = text }
                else { throw invalid }
                let suffix = (value as NSString).pathExtension.lowercased()
                guard !value.trimmingCharacters(in: .whitespaces).isEmpty, suffix.isEmpty || suffix == "png" else { throw invalid }
                path = value
            default:
                throw invalid
            }
        }
        guard include == nil, !options.preserveGaps || subset != nil else {
            throw SigmaError.invalid("Укажите ROWS или WHERE после INCLUDE или EXCLUDE. Для GAPS укажите отбор строк.")
        }
        options.timeAxis = try axis.settings()
        if let secondaryIDs {
            options.secondaryY = .init(columnIDs: secondaryIDs, title: secondaryTitle, references: secondaryReferences)
        } else if secondaryTitle != nil || !secondaryReferences.isEmpty {
            throw SigmaError.invalid("Укажите столбцы для SECSCALE после SCALE 2.")
        }
        let requests = lowess.map { TimeSeriesPlot.Smoothing(options: $0.options, grouping: $0.grouping) }
        let result = try TimeSeriesPlot.build(series, options: options, grouping: grouping, panels: facets, subset: subset,
                                             smoothing: requests, cancellation: cancellation)
        var outputs: [Column] = []
        var ids: [String] = []
        for (index, curve) in lowess.enumerated() {
            for (statistic, destinations) in curve.writes {
                outputs += try result.output(for: index, statistic: statistic)
                ids += try destinations.map { try destination($0, in: &sheet) }
            }
        }
        if !outputs.isEmpty { try sheet.storeAnalysisColumns(outputs, replacing: ids) }
        let timeColumns: [Column]
        if case .stamps(let columns) = options.timeAxis.scale { timeColumns = columns } else { timeColumns = [] }
        let sources = area ? (series + timeColumns + facets).map(\.id).reduce(into: [String]()) { ids, id in
            if !ids.contains(id) { ids.append(id) }
        } : nil
        return (result, path, ids.last, sources)
    }

    private static func binLocations(_ args: [Token], sheet: Worksheet, invalid: AtLine) throws -> [Double] {
        guard (1...1001).contains(args.count) else { throw invalid }
        if args.count == 1, let token = args.first, token.quoted || !token.value.contains(":"),
           try scalarArgument(token, sheet: sheet) == nil {
            let source = try column(token, in: sheet)
            guard source.kind == .numeric else { throw invalid }
            return source.values.compactMap(\.number)
        }
        return try args.flatMap { token in
            if let value = try scalarArgument(token, sheet: sheet) { return [value] }
            let pattern = token.value.split(separator: "/", omittingEmptySubsequences: false)
            guard !token.quoted, (1...2).contains(pattern.count) else { throw invalid }
            let bounds = pattern[0].split(separator: ":", omittingEmptySubsequences: false)
            let step = pattern.count == 1 ? 1 : Double(pattern[1])
            guard bounds.count == 2,
                  let lower = Double(bounds[0]), let upper = Double(bounds[1]),
                  let step, step.isFinite, step > 0 else { throw invalid }
            let steps = (upper - lower) / step
            guard steps.isFinite, steps >= 0, steps <= 1_000 else { throw invalid }
            let limit = Int((steps + 4 * steps.ulp).rounded(.down))
            return (0...limit).map { i in
                i == limit && abs(steps - Double(i)) <= 4 * steps.ulp ? upper : lower + Double(i) * step
            }
        }
    }

    private static func plotRows(_ args: [Token], length: Int, in sheet: Worksheet, invalid: AtLine) throws -> Set<Int> {
        var rows = Set<Int>()
        for token in args {
            guard !token.quoted else { throw invalid }
            let range = token.value.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(range.count) else { throw invalid }
            let ends = range[0].split(separator: ":", omittingEmptySubsequences: false)
            guard (1...2).contains(ends.count), range.count == 1 || ends.count == 2 else { throw invalid }
            let first = try seriesInteger(Token(value: String(ends[0])), sheet: sheet)
            let last = try seriesInteger(Token(value: String(ends[ends.count - 1])), sheet: sheet)
            let step = try range.dropFirst().first.map { try seriesInteger(Token(value: String($0)), sheet: sheet) } ?? 1
            guard first >= 1, last >= first, last <= length, step > 0 else { throw invalid }
            rows.formUnion(stride(from: first, through: last, by: min(step, last - first + 1)))
        }
        return rows
    }

    private static func timeUnitRange(_ token: Token, unit: TimeSeriesAxis.Unit, sheet: Worksheet)
        throws -> (first: Int, last: Int?, step: Int?) {
        let invalid = SigmaError.invalid("Проверьте диапазон для единицы «\(unit.title)».")
        guard !token.quoted else { throw invalid }
        let range = token.value.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(range.count) else { throw invalid }
        let ends = range[0].split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(ends.count), range.count == 1 || ends.count == 2 else { throw invalid }
        let first = try seriesInteger(Token(value: String(ends[0])), sheet: sheet)
        let last = try seriesInteger(Token(value: String(ends[ends.count - 1])), sheet: sheet)
        let step = try range.dropFirst().first.map { try seriesInteger(Token(value: String($0)), sheet: sheet) }
        guard unit.bounds.contains(first), unit.bounds.contains(last), last >= first, (step ?? 1) > 0 else { throw invalid }
        return (first, ends.count == 2 ? last : nil, step)
    }

    private static func seriesCorrelation(_ command: Command, method: SeriesCorrelations.Method, sheet: inout Worksheet,
                                          cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        func lagCount(_ token: Token) throws -> Int {
            guard let number = try scalarArgument(token, sheet: source), let value = Int(exactly: number), value > 0 else {
                throw SigmaError.invalid("Число лагов должно быть положительным целым.")
            }
            return value
        }
        var inputs = Array(command.main.tokens.dropFirst())
        var lags: Int?
        if method == .cross, inputs.count == 3 {
            lags = try lagCount(inputs.removeFirst())
        }
        guard inputs.count == (method == .cross ? 2 : 1) else {
            throw SigmaError.invalid("Для \(method.rawValue) укажите столбцы временных рядов.")
        }
        let coefficientKey: String
        switch method {
        case .autocorrelation: coefficientKey = "SACF"
        case .partial: coefficientKey = "SPACF"
        case .cross: coefficientKey = "SCCF"
        }
        let outputs: [String: SeriesCorrelations.Statistic] = [coefficientKey: .coefficient, "TSTATS": .t, "LBQSTATS": .ljungBox]
        let options = ["LAGS", "TITLE", "GSAVE"] + Array(outputs.keys)
        var writes: [(SeriesCorrelations.Statistic, Token)] = []
        var title: String?
        var used = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для \(method.rawValue).")
            guard clause.tokens.count == 2, !clause.tokens[0].quoted,
                  let option = options.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(option).inserted else { throw error }
            let arg = clause.tokens[1]
            switch option {
            case "LAGS":
                guard lags == nil else { throw error }
                lags = try lagCount(arg)
            case "TITLE":
                guard arg.quoted else { throw error }
                title = arg.value
            case "GSAVE":
                guard method == .cross, arg.quoted, !arg.value.trimmingCharacters(in: .whitespaces).isEmpty else { throw error }
                let suffix = (arg.value as NSString).pathExtension.lowercased()
                guard suffix.isEmpty || suffix == "png" else {
                    throw AtLine(number: clause.number, detail: "GSAVE сохраняет график в формате PNG.")
                }
            default:
                guard let output = outputs[option], output != .t || method != .cross,
                      output != .ljungBox || method == .autocorrelation else { throw error }
                writes.append((output, arg))
            }
        }
        let first = try column(inputs[0], in: source)
        let second = try inputs.dropFirst().first.map { try column($0, in: source) }
        let result = try SeriesCorrelations.fit(method, first: first, second: second, lags: lags,
                                               title: title, cancellation: cancellation)
        let destinations = try writes.map { try destination($0.1, in: &sheet) }
        if !destinations.isEmpty {
            try sheet.storeNumericColumns(writes.map { result.output($0.0) }, replacing: destinations)
        }
        return ([result.report(in: source)], destinations.last)
    }

    private static func multipleCorrespondence(_ command: Command, variables: [Token], sheet: inout Worksheet,
                                               cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let source = sheet
        let flags = ["INDICATORS", "ITABLE", "BURT", "SUPPLEMENTARY", "CPLOT"]
        let singles = ["CNAMES", "SCNAMES", "NCOMPONENTS"]
        let keywords = flags + singles + ["CSUPPLEMENTARY", "AXES", "COORDINATES"]
        var options: [String: [Token]] = [:]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let invalid = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для MCA.")
            let aliases = ["INDICATOR": "INDICATORS", "BURTTABLE": "BURT", "SUPPLEMENTARYPOINTS": "SUPPLEMENTARY"]
            let key = aliases[clause.verb] ?? keywords.first { $0 == clause.verb || $0.prefix(4) == clause.verb }
            guard !clause.tokens[0].quoted, let key, options[key] == nil else { throw invalid }
            let args = Array(clause.tokens.dropFirst())
            guard args.isEmpty == flags.contains(key), !singles.contains(key) || args.count == 1 else { throw invalid }
            options[key] = args
        }
        func labels(_ key: String) throws -> Column? {
            try options[key]?.first.map { try column($0, in: source) }
        }
        func integer(_ token: Token) throws -> Int {
            guard let value = try scalarArgument(token, sheet: source), let number = Int(exactly: value) else {
                throw SigmaError.invalid("Ожидается целое число оси или компоненты.")
            }
            return number
        }
        var display = MultipleCorrespondence.Display()
        display.indicatorTable = options["ITABLE"] != nil
        display.burtTable = options["BURT"] != nil
        display.columnPlot = options["CPLOT"] != nil
        display.showSupplementary = options["SUPPLEMENTARY"] != nil
        if let axes = options["AXES"] {
            guard axes.count.isMultiple(of: 2) else { throw SigmaError.invalid("AXES принимает пары осей Y и X.") }
            let numbers = try axes.map(integer)
            display.axes = stride(from: 0, to: numbers.count, by: 2).map { .init(x: numbers[$0 + 1], y: numbers[$0]) }
        }
        let selected = try variables.map { try column($0, in: source) }
        let supplementary = try expandColumns(options["CSUPPLEMENTARY"] ?? []).map { try column($0, in: source) }
        let fit = try MultipleCorrespondence.fit(selected, encoded: options["INDICATORS"] != nil, names: labels("CNAMES"),
                                                 components: options["NCOMPONENTS"]?.first.map(integer),
                                                 supplementary: supplementary, supplementaryNames: labels("SCNAMES"),
                                                 display: display, cancellation: cancellation)
        var written: [String] = []
        if let targets = options["COORDINATES"] {
            let destinations = try expandColumns(targets)
            guard (1...fit.retained).contains(destinations.count) else {
                throw SigmaError.invalid("Число выходных столбцов MCA должно соответствовать числу сохраняемых компонент.")
            }
            written = try store(Array(fit.coordinates().prefix(destinations.count)), in: &sheet, at: destinations[...])
        }
        return ([fit.report(in: source, inputs: selected.map(\.name))], written.last)
    }

    private static func correspondence(_ command: Command, variables: [Token], sheet: inout Worksheet,
                                       cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        typealias Analysis = CorrespondenceAnalysis
        let source = sheet
        let tables: [String: Analysis.TableKind] = [
            "CTABLE": .observed, "RPROFILES": .rowProfiles, "CPROFILES": .columnProfiles,
            "EXPECTEDS": .expected, "DIFFERENCES": .differences, "CHISQUARE": .chiSquare, "INERTIAS": .inertia
        ]
        let maps: [String: Analysis.Map] = [
            "RPLOT": .rows, "CPLOT": .columns, "SPLOT": .symmetric,
            "ARPLOT": .asymmetricRows, "ACPLOT": .asymmetricColumns
        ]
        let storage: [String: Analysis.Output] = [
            "SVTB": .contingency, "RPCOORDINATES": .rowPrincipal, "RSCOORDINATES": .rowStandard,
            "CPCOORDINATES": .columnPrincipal, "CSCOORDINATES": .columnStandard
        ]
        let flags = ["CONTINGENCY", "RCROSS", "CCROSS", "SUPPLEMENTARY"] + Array(tables.keys) + Array(maps.keys)
        let inputs = ["RNAMES", "CNAMES", "NCOMPONENTS", "RSUPPLEMENTARY", "CSUPPLEMENTARY", "SRNAMES", "SCNAMES", "AXES"]
        let keywords = flags + inputs + Array(storage.keys)
        var options: [String: [Token]] = [:]
        var display = Analysis.Display()
        var outputs: [(Analysis.Output, [Token])] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для CA.")
            let aliases = ["CONTINGENCYTABLE": "CONTINGENCY", "RSUPPLEMENTARYPOINTS": "RSUPPLEMENTARY",
                           "CSUPPLEMENTARYPOINTS": "CSUPPLEMENTARY", "SUPPLEMENTARYPOINTS": "SUPPLEMENTARY",
                           "CHISQUARES": "CHISQUARE"]
            let key = aliases[clause.verb] ?? keywords.first {
                $0 == clause.verb || $0.prefix(4) == clause.verb
            }
            guard !clause.tokens[0].quoted, let key, options[key] == nil else { throw error }
            let args = Array(clause.tokens.dropFirst())
            guard args.isEmpty == flags.contains(key) else { throw error }
            if ["RNAMES", "CNAMES", "NCOMPONENTS", "SRNAMES", "SCNAMES"].contains(key), args.count != 1 { throw error }
            options[key] = args
            if let table = tables[key] { display.tables.append(table) }
            if let map = maps[key] { display.maps.append(map) }
            if let output = storage[key] { outputs.append((output, try expandColumns(args))) }
        }
        display.showSupplementary = options["SUPPLEMENTARY"] != nil
        func integer(_ token: Token) throws -> Int {
            guard let value = try scalarArgument(token, sheet: source), let number = Int(exactly: value) else {
                throw SigmaError.invalid("Ожидается целое число оси или компоненты.")
            }
            return number
        }
        if let axes = options["AXES"] {
            guard axes.count.isMultiple(of: 2) else { throw SigmaError.invalid("AXES принимает пары осей Y и X.") }
            let numbers = try axes.map(integer)
            display.axes = stride(from: 0, to: numbers.count, by: 2).map { .init(x: numbers[$0 + 1], y: numbers[$0]) }
        }
        func labels(_ key: String) throws -> Column? {
            try options[key]?.first.map { try column($0, in: source) }
        }
        func supplementary(_ key: String, _ names: String, count: Int) throws -> [Analysis.Supplement] {
            let columns = try expandColumns(options[key] ?? []).map { try column($0, in: source) }
            return try Analysis.Supplement.read(columns, names: labels(names), count: count)
        }
        let selected = try variables.map { try column($0, in: source) }
        let rowNames = try labels("RNAMES"), columnNames = try labels("CNAMES")
        let crossRows = options["RCROSS"] != nil, crossColumns = options["CCROSS"] != nil
        let table: Analysis.Table
        if options["CONTINGENCY"] != nil {
            guard !crossRows, !crossColumns else {
                throw SigmaError.invalid("RCROSS и CCROSS используются с исходными категориальными столбцами.")
            }
            table = try .contingency(selected, rowNames: rowNames, columnNames: columnNames)
        } else {
            let rowWidth = crossRows ? 2 : 1, colWidth = crossColumns ? 2 : 1
            guard selected.count == rowWidth + colWidth else {
                throw SigmaError.invalid("Число категориальных столбцов должно соответствовать RCROSS и CCROSS.")
            }
            table = try .categories(rows: Array(selected.prefix(rowWidth)), columns: Array(selected.suffix(colWidth)),
                                    rowNames: rowNames, columnNames: columnNames, cancellation: cancellation)
        }
        let result = try Analysis.fit(table, components: options["NCOMPONENTS"]?.first.map(integer),
                                      supplementaryRows: supplementary("RSUPPLEMENTARY", "SRNAMES", count: table.columnNames.count),
                                      supplementaryColumns: supplementary("CSUPPLEMENTARY", "SCNAMES", count: table.rowNames.count),
                                      display: display, cancellation: cancellation)
        var written: [String] = []
        for (output, targets) in outputs {
            let values = result.output(output)
            guard (1...values.count).contains(targets.count), output != .contingency || targets.count == values.count else {
                throw SigmaError.invalid("Число выходных столбцов CA не совпадает с размером результата.")
            }
            written += try store(Array(values.prefix(targets.count)), in: &sheet, at: targets[...])
        }
        guard Set(written).count == written.count else { throw SigmaError.invalid("Укажите разные выходные столбцы CA.") }
        return ([result.report(in: source, inputs: selected.map(\.name))], written.last)
    }

    private static func itemAnalysis(_ command: Command, variables: [Token], sheet: Worksheet,
                                     cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let results: [String: ItemAnalysis.Sections] = [
            "RCORRELATION": .correlation, "RCOVARIANCE": .covariance, "RSUMMARY": .summary,
            "RALPHA": .alpha, "ROMIT": .omitted
        ]
        let options = Array(results.keys) + ["STANDARDIZE", "GMATRIX"]
        var used = Set<String>()
        var sections: ItemAnalysis.Sections = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            guard clause.tokens.count == 1, !clause.tokens[0].quoted,
                  let key = options.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else {
                throw AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ITEMANALYSIS.")
            }
            if let result = results[key] { sections.insert(result) }
        }
        if sections.isEmpty { sections = .standard }
        if used.contains("GMATRIX") { sections.insert(.matrixPlot) }
        let columns = try variables.map { try column($0, in: sheet) }
        let result = try ItemAnalysis.fit(columns, standardized: used.contains("STANDARDIZE"), sections: sections,
                                          cancellation: cancellation)
        return ([result.report(in: sheet)], nil)
    }

    private static func discriminant(_ command: Command, variables: [Token], sheet: inout Worksheet,
                                     cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        guard let code = variables.first, variables.count > 1 else {
            throw SigmaError.invalid("Для DISCRIMINANT укажите группы и числовые предикторы.")
        }
        let source = sheet
        let grouping = try column(code, in: source)
        let predictors = try variables.dropFirst().map { try column($0, in: source) }
        let keywords = ["QUADRATIC", "PRIORS", "XVAL", "LDF", "FITS", "PREDICT", "BRIEF"]
        var used = Set<String>()
        var method = DiscriminantAnalysis.Method.linear
        var priors: [Double]?
        var crossValidation = false
        var detail = 2
        var coefficients: [Token] = []
        var fits: [Token] = []
        var newObservations: [[DiscriminantAnalysis.PredictionInput]] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для DISCRIMINANT.")
            guard !clause.tokens[0].quoted,
                  let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  key == "PREDICT" || used.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            switch key {
            case "QUADRATIC":
                guard args.isEmpty else { throw error }
                method = .quadratic
            case "XVAL":
                guard args.isEmpty else { throw error }
                crossValidation = true
            case "PRIORS":
                let values = try args.compactMap { try scalarArgument($0, sheet: source) }
                guard !values.isEmpty, values.count == args.count else { throw error }
                priors = values
            case "BRIEF":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: source),
                      let level = Int(exactly: value), (0...4).contains(level) else { throw error }
                detail = level
            case "LDF":
                guard !args.isEmpty else { throw error }
                coefficients = try expandColumns(args)
            case "FITS":
                fits = try expandColumns(args)
                guard (1...2).contains(fits.count) else { throw error }
            case "PREDICT":
                let expanded = try expandColumns(args)
                guard expanded.count == predictors.count else { throw error }
                newObservations.append(try expanded.map { token in
                    if let number = try scalarArgument(token, sheet: source) { return .constant(number) }
                    let data = try column(token, in: source)
                    guard data.kind == .numeric else { throw error }
                    return .column(data.sampleNumbers)
                })
            default: throw error
            }
        }
        guard coefficients.isEmpty || method == .linear else {
            throw SigmaError.invalid("LDF доступна для линейной дискриминантной функции.")
        }
        guard fits.count < 2 || crossValidation else {
            throw SigmaError.invalid("Второй столбец FITS требует XVAL.")
        }
        var result = try DiscriminantAnalysis.fit(grouping: grouping, predictors: predictors, method: method,
                                                 priorWeights: priors, crossValidation: crossValidation,
                                                 detail: detail, cancellation: cancellation)
        for batch in newObservations { try result.addPredictions(batch, cancellation: cancellation) }
        var written: [String] = []
        if !coefficients.isEmpty {
            guard coefficients.count == result.groups.count else {
                throw SigmaError.invalid("Задайте по одному столбцу LDF на группу.")
            }
            written = try store(result.coefficientColumns(), in: &sheet, at: coefficients[...])
        }
        if !fits.isEmpty {
            let ids = try fits.map { try self.destination($0, in: &sheet) }
            guard Set(written + ids).count == written.count + ids.count else {
                throw SigmaError.invalid("Укажите разные выходные столбцы DISCRIMINANT.")
            }
            var output = [result.fitColumn()]
            if fits.count == 2 { output.append(result.fitColumn(validated: true)) }
            try sheet.storeAnalysisColumns(output, replacing: ids)
            written += ids
        }
        return (detail == 0 ? [] : [result.report(in: source)], written.last)
    }

    private static func kMeans(_ command: Command, variables: [Token], sheet: inout Worksheet,
                               cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let keywords = ["NUMBER", "INITIAL", "STANDARDIZE", "MEMBERSHIP", "DISTANCE", "BRIEF"]
        var used = Set<String>()
        var initial: KMeans.InitialPartition?
        var standardized = false
        var detail = 2
        var membership: Token?
        var distances: [Token] = []
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) и её аргументы для KMEANS.")
            guard !clause.tokens[0].quoted, let key = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  used.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            switch key {
            case "NUMBER", "BRIEF":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet),
                      let integer = Int(exactly: value) else { throw error }
                if key == "NUMBER" {
                    guard initial == nil else { throw error }
                    initial = .count(integer)
                } else {
                    guard (0...2).contains(integer) else { throw error }
                    detail = integer
                }
            case "INITIAL":
                guard args.count == 1, initial == nil else { throw error }
                initial = .column(try column(args[0], in: sheet))
            case "STANDARDIZE":
                guard args.isEmpty else { throw error }
                standardized = true
            case "MEMBERSHIP":
                guard args.count == 1 else { throw error }
                membership = args[0]
            case "DISTANCE":
                guard !args.isEmpty else { throw error }
                distances = try expandColumns(args)
            default: throw error
            }
        }
        guard let initial else {
            throw SigmaError.invalid("Для KMEANS задайте NUMBER или INITIAL.")
        }
        let columns = try variables.map { try column($0, in: sheet) }
        let result = try KMeans.fit(columns, initial: initial, standardized: standardized, detail: detail, cancellation: cancellation)
        let report = result.report(in: sheet)
        var written: [String] = []
        if let membership {
            written += try store([result.partition.membershipColumn()], in: &sheet, at: [membership][...])
        }
        if !distances.isEmpty {
            guard distances.count == result.partition.clusters.count, result.partition.canStoreCentroidDistances else {
                throw SigmaError.invalid("Задайте по одному столбцу расстояний на кластер с учётом лимита ячеек проекта.")
            }
            written += try store(result.partition.centroidDistanceColumns(), in: &sheet, at: distances[...])
        }
        guard Set(written).count == written.count else {
            throw SigmaError.invalid("Укажите разные выходные столбцы KMEANS.")
        }
        return (detail == 0 ? [] : [report], written.last)
    }

    private static func cluster(_ command: Command, variables: [Token], mode: HierarchicalClustering.Mode,
                                sheet: inout Worksheet, cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        typealias Clustering = HierarchicalClustering
        let links: [String: Clustering.Linkage] = [
            "SINGLE": .single, "AVERAGE": .average, "COMPLETE": .complete, "MCQUITTY": .mcquitty,
            "CENTROID": .centroid, "MEDIAN": .median, "WARD": .ward
        ]
        let distances: [String: Clustering.Distance] = [
            "EUCLIDEAN": .euclidean, "SQEUCLIDEAN": .squaredEuclidean, "PEARSON": .pearson,
            "SQPEARSON": .squaredPearson, "MANHATTAN": .manhattan,
            "CORRELATION": .correlation, "ABSCORRELATION": .absoluteCorrelation
        ]
        let keywords = Array(links.keys) + Array(distances.keys) + [
            "STANDARDIZE", "NUMBER", "CUT", "DENDROGRAM", "TITLE", "CASE", "YSIMILARITY", "YDISTANCE",
            "PERPAGE", "DMATRIX", "MEMBERSHIP", "DISTANCE", "BRIEF"
        ]
        var linkage: Clustering.Linkage?
        var distance: Clustering.Distance?
        var partition = Clustering.Partition.all
        var display = Clustering.Display()
        display.dendrogram = false
        var standardized = false
        var caseLabels: Column?
        var matrixOutput: Int?
        var membership: Token?
        var centroidDistances: [Token] = []
        var used = Set<String>()

        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) и её аргументы.")
            let verb = clause.verb == "DENDOGRAM" ? "DENDROGRAM" : clause.verb
            guard !clause.tokens[0].quoted,
                  let key = keywords.first(where: { $0 == verb || $0.prefix(4) == verb }),
                  used.insert(key).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            if let choice = links[key] {
                guard args.isEmpty, linkage == nil else { throw error }
                linkage = choice
            } else if let choice = distances[key] {
                guard args.isEmpty, distance == nil, mode.distances.contains(choice) else { throw error }
                distance = choice
            } else {
                switch key {
                case "STANDARDIZE":
                    guard args.isEmpty, mode == .observations else { throw error }
                    standardized = true
                case "NUMBER", "CUT":
                    guard partition == .all, args.count == 1, let value = try scalarArgument(args[0], sheet: sheet) else { throw error }
                    if key == "NUMBER" {
                        guard let count = Int(exactly: value) else { throw error }
                        partition = .count(count)
                    } else {
                        partition = .similarity(value)
                    }
                case "DENDROGRAM":
                    guard args.isEmpty else { throw error }
                    display.dendrogram = true
                case "TITLE":
                    guard display.dendrogram, args.count == 1, args[0].quoted else { throw error }
                    display.title = args[0].value
                case "CASE":
                    guard display.dendrogram, mode == .observations, args.count == 1 else { throw error }
                    caseLabels = try column(args[0], in: sheet)
                case "YSIMILARITY", "YDISTANCE":
                    guard display.dendrogram, args.isEmpty, !(used.contains("YSIMILARITY") && used.contains("YDISTANCE")) else { throw error }
                    display.axis = key == "YSIMILARITY" ? .similarity : .distance
                case "PERPAGE", "BRIEF":
                    guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), let number = Int(exactly: value) else { throw error }
                    if key == "BRIEF" {
                        guard (0...2).contains(number) else { throw error }
                        display.detail = number
                    } else {
                        guard display.dendrogram, number > 0 else { throw error }
                        display.perPage = number
                    }
                case "DMATRIX":
                    guard args.count == 1, let id = try matrixNumber(args[0], in: sheet) else { throw error }
                    matrixOutput = id
                case "MEMBERSHIP":
                    guard mode == .observations, args.count == 1 else { throw error }
                    membership = args[0]
                case "DISTANCE":
                    guard mode == .observations, !args.isEmpty else { throw error }
                    centroidDistances = try expandColumns(args)
                default: throw error
                }
            }
        }
        if membership != nil || !centroidDistances.isEmpty {
            guard partition != .all else { throw SigmaError.invalid("Для записи разбиения задайте NUMBER или CUT.") }
        }
        let result: Clustering.Result
        if variables.count == 1, let id = try matrixNumber(variables[0], in: sheet) {
            guard distance == nil, !standardized, centroidDistances.isEmpty else {
                throw SigmaError.invalid("Для готовой матрицы уже задана метрика. Расстояния до центроидов требуют исходных наблюдений.")
            }
            result = try Clustering.fitMatrix(sheet.matrixColumns(id), mode: mode, linkage: linkage ?? .single,
                                              partition: partition, caseLabels: caseLabels, display: display, cancellation: cancellation)
        } else {
            let columns = try variables.map { try column($0, in: sheet) }
            result = try Clustering.fit(columns, mode: mode, linkage: linkage ?? .single, metric: distance, standardized: standardized,
                                        partition: partition, caseLabels: caseLabels, display: display, cancellation: cancellation)
        }
        let report = result.report(in: sheet)
        var written: [String] = []
        if let membership {
            written += try store([result.membershipColumn()], in: &sheet, at: [membership][...])
        }
        if !centroidDistances.isEmpty {
            guard centroidDistances.count == result.clusters.count else {
                throw SigmaError.invalid("Задайте по одному столбцу расстояний для каждого итогового кластера.")
            }
            written += try store(result.centroidDistanceColumns(), in: &sheet, at: centroidDistances[...])
        }
        guard Set(written).count == written.count else {
            throw SigmaError.invalid("Укажите для результатов кластеризации разные выходные столбцы.")
        }
        if let matrixOutput { try sheet.storeMatrix(result.distanceColumns(), id: matrixOutput) }
        return (display.detail == 0 ? [] : [report], written.last)
    }

    private static func factorAnalysis(_ command: Command, variables: [Token], sheet: inout Worksheet,
                                       cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        typealias Method = FactorAnalysis
        let rotations: [String: Method.Rotation] = ["VMAX": .varimax, "QMAX": .quartimax, "EMAX": .equimax, "OMAX": .orthomax]
        let plots: [String: Method.Plot] = ["GSCREE": .scree, "GSCORE": .scores, "GLOADING": .loadings, "GBIPLOT": .biplot]
        let output: [String: Method.Output] = ["LOADINGS": .loadings, "COEFFICIENTS": .coefficients, "SCORES": .scores,
                                               "EIGEN": .eigenvalues, "RESIDUAL": .residual, "ROTMAT": .rotation]
        let keywords = ["ML", "NFACTORS", "CORRELATION", "COVARIANCE", "PRIORS", "MAXITERATIONS", "CONVERGENCE",
                        "INLOADINGS", "SORT", "BRIEF"] + Array(rotations.keys) + Array(plots.keys) + Array(output.keys)
        var options = Method.Options()
        options.maxIterations = 20
        var matrixColumns: [Column] = [], suppliedLoadings: [Column] = []
        var stored: [(Method.Output, [Token])] = []
        var plot: Method.Plot?
        var detail: Int?
        var sorted = false
        var cutoff: Double?
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) и её аргументы для FACTOR.")
            guard !clause.tokens[0].quoted,
                  let keyword = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(keyword).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            if let method = rotations[keyword] {
                guard options.rotation == .none else { throw error }
                options.rotation = method
                if method == .orthomax {
                    guard args.count == 1, let number = try scalarArgument(args[0], sheet: sheet) else { throw error }
                    options.gamma = number
                } else if !args.isEmpty { throw error }
            } else if let section = plots[keyword] {
                guard args.isEmpty else { throw error }
                if plot == nil { plot = section }
            } else if let quantity = output[keyword] {
                let destinations = try expandColumns(args)
                guard !destinations.isEmpty else { throw error }
                if quantity == .eigenvalues {
                    stored.append((quantity, [destinations[0]]))
                    if destinations.count > 1 { stored.append((.eigenvectors, Array(destinations.dropFirst()))) }
                } else {
                    stored.append((quantity, destinations))
                }
            } else {
                switch keyword {
                case "ML":
                    guard args.isEmpty else { throw error }
                    options.extraction = .maximumLikelihood
                case "CORRELATION", "COVARIANCE":
                    guard !(seen.contains("CORRELATION") && seen.contains("COVARIANCE")) else { throw error }
                    options.matrix = keyword == "CORRELATION" ? .correlation : .covariance
                    if args.count == 1, let id = try matrixNumber(args[0], in: sheet) {
                        matrixColumns = try sheet.matrixColumns(id)
                    } else {
                        matrixColumns = try expandColumns(args).map { try column($0, in: sheet) }
                    }
                case "INLOADINGS":
                    suppliedLoadings = try expandColumns(args).map { try column($0, in: sheet) }
                    guard !suppliedLoadings.isEmpty else { throw error }
                case "PRIORS":
                    guard args.count == 1 else { throw error }
                    let column = try column(args[0], in: sheet)
                    let values = column.sampleNumbers.compactMap { $0 }
                    guard column.kind == .numeric, values.count == column.sampleNumbers.count, !values.isEmpty else { throw error }
                    options.priorCommunalities = values
                case "NFACTORS", "MAXITERATIONS", "BRIEF":
                    guard args.count == 1, let number = try scalarArgument(args[0], sheet: sheet),
                          let integer = Int(exactly: number) else { throw error }
                    if keyword == "NFACTORS" { options.count = integer }
                    else if keyword == "MAXITERATIONS" { options.maxIterations = integer }
                    else {
                        guard (0...3).contains(integer) else { throw error }
                        detail = integer
                    }
                case "CONVERGENCE":
                    guard args.count == 1, let number = try scalarArgument(args[0], sheet: sheet) else { throw error }
                    options.convergence = number
                case "SORT":
                    guard args.count <= 1 else { throw error }
                    sorted = true
                    if let first = args.first {
                        guard let limit = try scalarArgument(first, sheet: sheet), limit >= 0 else { throw error }
                        cutoff = limit
                    }
                default: throw error
                }
            }
        }
        let inputs = matrixColumns.isEmpty ? try variables.map { try column($0, in: sheet) } : []
        let result = try Method.fit(inputs, options: options, matrixColumns: matrixColumns, initialLoadings: suppliedLoadings,
                                    cancellation: cancellation)
        let report = result.report(in: sheet, plot: plot, detail: detail, sorted: sorted, cutoff: cutoff)
        var used = Set<String>(), usedMatrices = Set<Int>()
        var lastID: String?
        for (quantity, targets) in stored {
            let values = result.columns(quantity)
            guard !values.isEmpty else {
                throw SigmaError.invalid("Результат «\(quantity.rawValue)» недоступен.")
            }
            if [.eigenvectors, .residual, .rotation].contains(quantity),
               targets.count == 1, let id = try matrixNumber(targets[0], in: sheet) {
                guard usedMatrices.insert(id).inserted else {
                    throw SigmaError.invalid("Укажите отдельную матрицу для каждого результата FACTOR.")
                }
                try sheet.storeMatrix(values, id: id)
            } else {
                guard values.count == targets.count else {
                    throw SigmaError.invalid("Проверьте число столбцов для результата «\(quantity.rawValue)».")
                }
                let ids = try store(values, in: &sheet, at: targets[...])
                guard ids.allSatisfy({ used.insert($0).inserted }) else {
                    throw SigmaError.invalid("Укажите отдельные столбцы для результатов FACTOR.")
                }
                lastID = ids.last
            }
        }
        return (detail == 0 ? [] : [report], lastID)
    }

    private static func principalComponents(_ command: Command, variables: [Token], sheet: inout Worksheet,
                                            cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        let outputs: [String: PrincipalComponents.Output] = [
            "SCORES": .scores, "COEFFICIENTS": .coefficients, "EIGEN": .eigenvalues, "DISTANCE": .distances,
        ]
        let plots: [String: PrincipalComponents.Plot] = [
            "GSCREE": .scree, "GSCORE": .scores, "GLOADING": .loadings, "GBIPLOT": .biplot, "GOUTLIER": .outliers,
        ]
        let keywords = Array(outputs.keys) + Array(plots.keys) + ["COVARIANCE", "NCOMP"]
        let inputs = try variables.map { try column($0, in: sheet) }
        var matrix = PrincipalComponents.Matrix.correlation
        var count: Int?
        var selectedPlot: PrincipalComponents.Plot?
        var destinations: [(PrincipalComponents.Output, [Token])] = []
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) и её аргументы для PCA.")
            guard !clause.tokens[0].quoted, let keyword = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(keyword).inserted else { throw error }
            let args = Array(clause.tokens.dropFirst())
            if let output = outputs[keyword] {
                let columns = try expandColumns(args)
                guard !columns.isEmpty, (output != .eigenvalues && output != .distances) || columns.count == 1 else { throw error }
                destinations.append((output, columns))
            } else if keyword == "NCOMP" {
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), let exact = Int(exactly: value) else { throw error }
                count = exact
            } else {
                guard args.isEmpty else { throw error }
                if keyword == "COVARIANCE" { matrix = .covariance }
                if selectedPlot == nil { selectedPlot = plots[keyword] }
            }
        }
        let result = try PrincipalComponents.fit(inputs, matrix: matrix, count: count, cancellation: cancellation)
        let report = result.report(in: sheet, preferredPlot: selectedPlot)
        var used = Set<String>()
        var lastID: String?
        for (output, targets) in destinations {
            let columns = result.columns(output)
            guard targets.count <= columns.count else {
                throw SigmaError.invalid("Число выходных столбцов превышает число рассчитанных компонент.")
            }
            let ids = try store(Array(columns.prefix(targets.count)), in: &sheet, at: targets[...])
            guard ids.allSatisfy({ used.insert($0).inserted }) else {
                throw SigmaError.invalid("Укажите отдельный столбец для каждого ряда результатов PCA.")
            }
            lastID = ids.last
        }
        return ([report], lastID)
    }

    private static func generalizedModel(_ command: Command, fittedLine: Bool, sheet: inout Worksheet,
                                         cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        guard command.main.tokens.count == 1 else { throw SigmaError.invalid("Укажите столбцы в подкомандах RESPONSE и CONTINUOUS.") }
        let original = sheet
        var response: Column?, trials: Column?, frequency: Column?, weights: Column?
        var predictors: [Column] = [], factors: [Column] = []
        var event: Cell?, eventName: String?, binomialLink: BinaryLogistic.Link?, poissonLink: PoissonRegression.Link?
        var terms: [RegressionTerm]?
        var level = 0.95, confidenceBand = false
        var outputs: [(String, Token)] = []
        var seen = Set<String>()
        let shared = ["RESPONSE", "CONTINUOUS", "FREQUENCY", "CONFIDENCE", "REVENT", "EVNAME", "LOGIT", "NORMIT", "GOMPIT",
                      "FITS", "RESIDUALS", "SRESIDUALS", "COEFFICIENTS"]
        let keywords = shared + (fittedLine ? ["GFLINE", "PROPORTIONS", "DCONFIDENCE"]
            : ["BINOMIAL", "POISSON", "LOG", "SQRT", "IDENTITY", "CATEGORICAL", "TERMS", "WEIGHT", "CONSTANT", "WALD", "EFFECT"])
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) и её аргументы для \(command.main.verb).")
            guard !clause.tokens[0].quoted, let keyword = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(keyword).inserted else { throw error }
            let arguments = Array(clause.tokens.dropFirst())
            switch keyword {
            case "RESPONSE":
                guard (1...2).contains(arguments.count) else { throw error }
                response = try column(arguments[0], in: sheet)
                if arguments.count == 2 { trials = try column(arguments[1], in: sheet) }
            case "CONTINUOUS", "CATEGORICAL":
                let columns = try expandColumns(arguments).map { try column($0, in: sheet) }
                guard !columns.isEmpty, !fittedLine || columns.count == 1 else { throw error }
                if keyword == "CONTINUOUS" {
                    guard columns.allSatisfy({ $0.kind != .text && (!fittedLine || $0.kind == .numeric) }) else { throw error }
                    predictors = columns.map { Column(id: $0.id, name: $0.name, kind: .numeric, values: $0.values) }
                } else { factors = columns }
            case "FREQUENCY", "WEIGHT":
                guard arguments.count == 1 else { throw error }
                if keyword == "FREQUENCY" { frequency = try column(arguments[0], in: sheet) }
                else { weights = try column(arguments[0], in: sheet) }
            case "LOGIT", "NORMIT", "GOMPIT":
                guard arguments.isEmpty, binomialLink == nil, poissonLink == nil else { throw error }
                binomialLink = BinaryLogistic.Link.allCases.first { $0.rawValue.uppercased() == keyword }
            case "LOG", "SQRT", "IDENTITY":
                guard arguments.isEmpty, binomialLink == nil, poissonLink == nil else { throw error }
                poissonLink = PoissonRegression.Link.allCases.first { $0.rawValue.uppercased() == keyword }
            case "BINOMIAL", "POISSON", "CONSTANT", "WALD", "EFFECT":
                guard arguments.isEmpty, !(seen.contains("BINOMIAL") && seen.contains("POISSON")) else { throw error }
            case "TERMS":
                guard !arguments.isEmpty else { throw error }
                terms = try modelTerms(arguments, sheet: sheet, error: error)
            case "CONFIDENCE":
                guard arguments.count == 1, let amount = try scalarArgument(arguments[0], sheet: sheet),
                      amount > 0, amount < 100 else { throw error }
                level = amount / 100
            case "REVENT":
                guard arguments.count == 1 else { throw error }
                let value = arguments[0]
                if let id = try SessionCalculator.constantID(value) {
                    guard let constant = sheet.resolvedConstant(id), constant.cell != .missing else { throw error }
                    event = constant.cell
                } else if let number = value.number, number.isFinite {
                    event = .number(number)
                } else if value.quoted {
                    event = .text(value.value)
                } else { throw error }
            case "EVNAME":
                guard arguments.count == 1, arguments[0].quoted, !arguments[0].value.isEmpty else { throw error }
                eventName = arguments[0].value
            case "GFLINE", "PROPORTIONS", "DCONFIDENCE":
                guard arguments.isEmpty else { throw error }
                if keyword == "DCONFIDENCE" { confidenceBand = true }
            case "FITS", "RESIDUALS", "SRESIDUALS", "COEFFICIENTS":
                guard arguments.count == 1 else { throw error }
                outputs.append((keyword, arguments[0]))
            default: throw error
            }
        }
        guard let response, !predictors.isEmpty || !factors.isEmpty else {
            throw SigmaError.invalid("Укажите отклик в RESPONSE и предикторы в CONTINUOUS или CATEGORICAL.")
        }
        guard (trials == nil || event == nil), (eventName == nil || trials != nil) else {
            throw SigmaError.invalid("Используйте REVENT с двоичным откликом или EVNAME с числами событий и испытаний.")
        }
        let factorIDs = Set(factors.map(\.id))
        var columns = predictors + factors
        let declared = Set(columns.map(\.id))
        guard declared.count == columns.count else { throw SigmaError.invalid("Предиктор повторяется в CONTINUOUS или CATEGORICAL.") }
        if let terms {
            let used = Set(terms.flatMap(\.predictorIDs))
            guard used.isSubset(of: declared) else { throw SigmaError.invalid("Для каждого столбца TERMS укажите CONTINUOUS или CATEGORICAL.") }
            columns = columns.filter { used.contains($0.id) }
        }
        let poisson = seen.contains("POISSON")
        let coding: RegressionFactorCoding = seen.contains("EFFECT") ? .effects : .reference
        let makeReport: (Worksheet) -> AnalysisRun
        let estimates: [Double]
        let observations: [(row: Int, fit: Double, residual: Double, standardized: Double?)]
        if poisson {
            guard trials == nil, event == nil, eventName == nil, binomialLink == nil else {
                throw SigmaError.invalid("Для POISSON укажите один отклик и связь LOG, SQRT или IDENTITY.")
            }
            let result = try PoissonRegression.fit(response: response, predictors: columns, categorical: factorIDs,
                explicitTerms: terms, factorCoding: coding, frequency: frequency, weights: weights,
                confidence: level, link: poissonLink ?? .log, cancellation: cancellation)
            observations = result.observations.map { ($0.row, $0.fitted, $0.residual, $0.standardizedResidual) }
            estimates = result.coefficients.map(\.estimate)
            makeReport = { result.report(in: $0, frequency: frequency, weights: weights) }
        } else {
            guard poissonLink == nil, weights == nil else { throw SigmaError.invalid("Для BINOMIAL укажите связь LOGIT, NORMIT или GOMPIT. Частоты задаются через FREQUENCY.") }
            let result = try BinaryLogistic.fit(response: response, event: event, trials: trials, frequency: frequency,
                predictors: columns, categorical: factorIDs, explicitTerms: terms, factorCoding: coding,
                confidence: level, link: binomialLink ?? .logit, line: fittedLine ? .init(showConfidence: confidenceBand) : nil,
                cancellation: cancellation)
            observations = result.observations.map { ($0.row, $0.probability, $0.devianceResidual, $0.standardizedResidual) }
            estimates = result.coefficients.map(\.estimate)
            makeReport = { result.report(in: $0, trials: trials, frequency: frequency, eventName: eventName) }
        }
        let outputColumns = outputs.map { (kind, _) -> Column in
            var values = Array(repeating: Cell.missing, count: max(original.rowCount, estimates.count))
            if kind == "COEFFICIENTS" {
                for (index, estimate) in estimates.enumerated() { values[index] = .number(estimate) }
            } else {
                for observation in observations {
                    let number: Double? = switch kind {
                    case "FITS": observation.fit
                    case "RESIDUALS": observation.residual
                    default: observation.standardized
                    }
                    values[observation.row - 1] = number.map(Cell.number) ?? .missing
                }
            }
            return Column(id: kind, name: kind, kind: .numeric, values: values)
        }
        let ids = outputs.isEmpty ? [] : try store(outputColumns, in: &sheet, at: outputs.map(\.1)[...])
        let inputIDs = [response.id, trials?.id, frequency?.id, weights?.id].compactMap { $0 } + columns.map(\.id)
        let source = inputIDs.contains(where: ids.contains) ? original : sheet
        return ([makeReport(source)], ids.last)
    }

    private static func oneWayANOVA(_ command: Command, sheet: Worksheet,
                                    cancellation: () throws -> Void) throws -> AnalysisRun {
        let syntax = SigmaError.invalid("Для ONEWAY укажите один отклик и CATEGORICAL либо несколько столбцов откликов.")
        guard command.main.tokens.count == 1 else { throw syntax }
        let output: [String: OneWayANOVA.Output] = [
            "GINTPLOT": .meanIntervals, "TGROUPING": .grouping, "TMTEST": .pairTable, "GMCI": .pairIntervals
        ]
        let comparisons: [String: OneWayANOVA.Comparison] = ["TUKEY": .tukey, "FISHER": .fisher, "GAMES": .gamesHowell]
        let keys = ["RESPONSE", "CATEGORICAL", "CONFIDENCE", "WELCH"] + output.keys + comparisons.keys
        var seen = Set<String>(), outputs = Set<OneWayANOVA.Output>()
        var responses: [Column] = [], factor: Column?
        var confidence = 0.95, comparisonErrorRate = 0.05
        var comparison = OneWayANOVA.Comparison.none
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = clause.tokens.dropFirst()
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для ONEWAY.")
            guard clause.tokens.first?.quoted == false,
                  let key = keys.first(where: { $0 == clause.verb || (clause.verb.count == 4 && $0.hasPrefix(clause.verb)) }),
                  seen.insert(key).inserted else { throw error }
            switch key {
            case "RESPONSE":
                guard !args.isEmpty else { throw error }
                responses = try expandColumns(Array(args)).map { try column($0, in: sheet) }
            case "CATEGORICAL":
                guard args.count == 1, let token = args.first else { throw error }
                factor = try column(token, in: sheet)
            case "CONFIDENCE":
                guard args.count == 1, let token = args.first, let value = try scalarArgument(token, sheet: sheet),
                      value > 0, value < 100 else { throw error }
                confidence = value / 100
            default:
                if let method = comparisons[key] {
                    guard comparison == .none, args.count <= 1 else { throw error }
                    if let token = args.first {
                        guard let value = try scalarArgument(token, sheet: sheet), value > 0, value < 1 else { throw error }
                        comparisonErrorRate = value
                    }
                    comparison = method
                } else {
                    guard args.isEmpty else { throw error }
                    if let flag = output[key] { outputs.insert(flag) }
                }
            }
        }
        let input: OneWayANOVA.Input
        if let factor, responses.count == 1 { input = .stacked(response: responses[0], factor: factor) }
        else if factor == nil, responses.count >= 2 { input = .separate(responses) }
        else { throw syntax }
        let method: OneWayANOVA.Method = seen.contains("WELCH") ? .welch : .pooled
        if outputs.isDisjoint(with: [.grouping, .pairTable, .pairIntervals]) { comparison = .none }
        var result = try OneWayANOVA.fit(input, method: method, comparison: comparison, confidence: confidence,
                                        comparisonErrorRate: comparison == .none ? nil : comparisonErrorRate, cancellation: cancellation)
        result.outputs = outputs
        var report = result.report(in: sheet, sourceColumns: responses + [factor].compactMap { $0 })
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return report
    }

    private static func compareMeans(_ command: Command, sheet: Worksheet, models: [AnalysisRun],
                                     cancellation: () throws -> Void) throws -> AnalysisRun {
        guard command.main.tokens.count == 2 else { throw SigmaError.invalid("Укажите отклик для COMPARE.") }
        let response = try column(command.main.tokens[1], in: sheet)
        let source = models.reversed().first { run in
            guard run.worksheetID == sheet.id else { return false }
            if let mixed = run.mixedEffects?.predictionModel {
                return mixed.responseID.map { $0 == response.id } ?? (mixed.response.caseInsensitiveCompare(response.name) == .orderedSame)
            }
            guard let other = run.predictionFit?.responseIdentity else { return false }
            return other.id.map { $0 == response.id } ?? (other.name.caseInsensitiveCompare(response.name) == .orderedSame)
        }
        guard let source, source.comparisonResponse != nil else {
            throw SigmaError.invalid("Для COMPARE у выбранного отклика должна быть сохранена общая линейная или смешанная модель.")
        }
        var seen = Set<String>(), methods: [MixedEffectsModel.ComparisonMethod] = []
        var terms: [RegressionTerm] = [], controls: [String: Cell] = [:]
        var confidence = 0.95, alternative = Alternative.twoSided
        let output = ["TGROUPING", "TMTEST", "GINTPLOT"]
        let options = ["PAIRWISE", "MCONTROL", "CONFIDENCE", "LEVELS", "ALTERNATIVE"] + output + MixedEffectsModel.ComparisonMethod.allCases.map(\.rawValue)
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для COMPARE.")
            guard clause.tokens.first?.quoted == false,
                  let key = options.first(where: { $0 == clause.verb }) ?? options.first(where: { $0.prefix(4) == clause.verb }),
                  seen.insert(key).inserted else { throw error }
            switch key {
            case "PAIRWISE", "MCONTROL":
                guard !seen.isSuperset(of: ["PAIRWISE", "MCONTROL"]) else { throw error }
                terms = try modelTerms(args, sheet: sheet, error: error)
            case "LEVELS":
                guard !args.isEmpty, args.count.isMultiple(of: 2) else { throw error }
                for index in stride(from: 0, to: args.count, by: 2) {
                    let factor = try column(args[index], in: sheet)
                    let token = args[index + 1]
                    let value: Cell
                    if let constant = try SessionCalculator.constantID(token), let saved = sheet.resolvedConstant(constant)?.cell {
                        value = saved
                    } else if factor.kind == .text, token.quoted { value = .text(token.value) }
                    else if factor.kind == .dateSerial, token.quoted,
                            let serial = WorksheetDates.editedSerial(token.value, display: factor.dateDisplay ?? .dateTime) { value = .number(serial) }
                    else if factor.kind != .text, let number = token.number, number.isFinite { value = .number(number) }
                    else { throw error }
                    guard value != .missing, controls.updateValue(value, forKey: factor.id) == nil else { throw error }
                }
            case "ALTERNATIVE", "CONFIDENCE":
                guard args.count == 1, let number = try scalarArgument(args[0], sheet: sheet) else { throw error }
                if key == "CONFIDENCE", number > 0, number < 100 { confidence = number / 100 }
                else if key == "ALTERNATIVE", [-1.0, 0, 1].contains(number) {
                    alternative = number < 0 ? .less : number > 0 ? .greater : .twoSided
                } else { throw error }
            default:
                guard args.isEmpty else { throw error }
                if let method = MixedEffectsModel.ComparisonMethod(rawValue: key) { methods.append(method) }
            }
        }
        let withControl = seen.contains("MCONTROL")
        guard withControl || seen.contains("PAIRWISE"), withControl == !controls.isEmpty,
              withControl || !seen.contains("ALTERNATIVE"), !methods.isEmpty else {
            throw SigmaError.invalid("Укажите PAIRWISE либо MCONTROL с LEVELS и выберите метод сравнения.")
        }
        if terms.isEmpty { terms = source.comparisonTerms.filter { $0.predictorIDs.count == 1 } }
        let defaults = seen.isDisjoint(with: output)
        let result = try source.compare(in: sheet, terms: terms, methods: methods, controls: controls, alternative: alternative,
                                        confidence: confidence, showIntervals: defaults || seen.contains("GINTPLOT"), cancellation: cancellation)
        var report = result.report(in: sheet, response: response.name, grouping: defaults || seen.contains("TGROUPING"),
                                   tests: defaults || seen.contains("TMTEST"))
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return report
    }

    private static func predict(_ command: Command, sheet: inout Worksheet, models: [AnalysisRun],
                                cancellation: () throws -> Void) throws -> (reports: [AnalysisRun], column: String?) {
        guard command.main.tokens.count == 2 else {
            throw SigmaError.invalid("Укажите один столбец отклика для команды PREDICT.")
        }
        let selector = command.main.tokens[1]
        let parts = selector.quoted ? selector.value.split(separator: "|") : []
        let source: AnalysisRun?
        if parts.count == 2, parts[0] == "multiple_regression" || parts[0] == "binary_logistic_regression" {
            let candidates = models.filter { run in
                if parts[0] == "multiple_regression" {
                    return run.storedLinearRegression != nil || (run.regression != nil && run.responseSurface != true)
                }
                if case .binary? = run.generalizedFit { return true }
                return false
            }
            guard let index = Int(parts[1]), index > 0, index <= candidates.count else {
                throw SigmaError.invalid("Номер модели PREDICT отсутствует в проекте.")
            }
            source = candidates[index - 1]
        } else {
            let response = try column(selector, in: sheet)
            let worksheetID = sheet.id
            source = models.reversed().first { run in
                guard run.worksheetID == worksheetID else { return false }
                if let mixed = run.mixedEffects?.predictionModel {
                    return mixed.responseID.map { $0 == response.id } ?? (mixed.response.caseInsensitiveCompare(response.name) == .orderedSame)
                }
                guard let identity = run.predictionFit?.responseIdentity else { return false }
                return identity.id.map { $0 == response.id } ?? (identity.name.caseInsensitiveCompare(response.name) == .orderedSame)
            }
        }
        if let model = source?.mixedEffects?.predictionModel {
            return try predictMixed(command, sheet: &sheet, model: model, cancellation: cancellation)
        }
        guard let source, let fit = source.predictionFit else {
            throw SigmaError.invalid("Для выбранного отклика нет сохранённой модели.")
        }

        let keywords = ["CPREDICTORS", "KPREDICTORS", "CCOVARIATES", "KCOVARIATES", "CWEIGHT", "KWEIGHT", "CONFIDENCE", "ITYPE", "TPREDICTION",
                        "NODEFAULT", "PFITS", "PSEFITS", "CLIMITS", "PLIMITS", "BPFITS", "BCLIMITS", "BPLIMITS"]
        typealias Statistic = GeneralizedPredictionBatch.Statistic
        let statistic: [String: (kind: Statistic, count: Int)] = [
            "PFITS": (.fit, 1), "PSEFITS": (.standardError, 1), "CLIMITS": (.confidence, 2), "PLIMITS": (.prediction, 2),
            "BPFITS": (.originalFit, 1), "BCLIMITS": (.originalConfidence, 2), "BPLIMITS": (.originalPrediction, 2)
        ]
        let defaults = source.factorialCovariateMeans
        let covariateOrder = fit.predictors.compactMap { defaults[$0.id] }.map(Cell.number)
        let defaulted = fit.predictors.map { defaults[$0.id] != nil }
        let factorCount = fit.predictors.count - covariateOrder.count
        func combine<T>(_ factors: [T], _ covariates: [T]) -> [T] {
            var factor = factors.makeIterator(), covariate = covariates.makeIterator()
            return defaulted.compactMap { $0 ? covariate.next() : factor.next() }
        }
        var seen = Set<String>()
        var ids: [String]?
        var covariateIDs: [String]?
        var scenarios: [[Cell]] = []
        var covariateScenarios: [[Cell]] = []
        var weightColumn: String?
        var weights: [Double] = []
        var confidence = 0.95
        var interval = PredictionIntervalKind.twoSided
        var outputs: [Statistic: [Token]] = [:]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) и её аргументы для PREDICT.")
            guard clause.tokens[0].quoted == false,
                  let keyword = keywords.first(where: { $0 == clause.verb || $0.prefix(4) == clause.verb }),
                  seen.insert(keyword).inserted || ["KPREDICTORS", "KCOVARIATES", "KWEIGHT"].contains(keyword) else { throw error }
            let arguments = Array(clause.tokens.dropFirst())
            switch keyword {
            case "CPREDICTORS", "CCOVARIATES":
                guard scenarios.isEmpty, covariateScenarios.isEmpty else { throw error }
                let tokens = try expandColumns(arguments)
                let columns = try tokens.map { try column($0, in: sheet).id }
                if keyword == "CCOVARIATES" {
                    guard !defaults.isEmpty, tokens.count == covariateOrder.count else { throw error }
                    covariateIDs = columns
                } else {
                    guard tokens.count == fit.predictors.count || tokens.count == factorCount else { throw error }
                    ids = columns
                }
            case "KPREDICTORS", "KCOVARIATES":
                guard ids == nil, covariateIDs == nil else { throw error }
                if keyword == "KCOVARIATES" {
                    guard !defaults.isEmpty, arguments.count == covariateOrder.count else { throw error }
                    covariateScenarios.append(try arguments.map {
                        guard let value = try scalarArgument($0, sheet: sheet), value.isFinite else { throw error }
                        return .number(value)
                    })
                    continue
                }
                guard arguments.count == fit.predictors.count || arguments.count == factorCount else { throw error }
                let values: [Cell] = try arguments.map { token in
                    if let index = try SessionCalculator.constantID(token) {
                        guard let constant = sheet.resolvedConstant(index), constant.cell != .missing else { throw error }
                        return constant.cell
                    }
                    if let number = token.number, number.isFinite { return .number(number) }
                    if token.quoted { return .text(token.value) }
                    throw error
                }
                scenarios.append(values)
            case "CWEIGHT":
                guard fit.hasPredictionIntervals, arguments.count == 1, weights.isEmpty else { throw error }
                weightColumn = try column(arguments[0], in: sheet).id
            case "KWEIGHT":
                guard fit.hasPredictionIntervals, arguments.count == 1, weightColumn == nil,
                      let value = try scalarArgument(arguments[0], sheet: sheet), value.isFinite, value > 0 else { throw error }
                weights.append(value)
            case "CONFIDENCE":
                guard arguments.count == 1, let level = try scalarArgument(arguments[0], sheet: sheet),
                      level > 0, level < 100 else { throw error }
                confidence = level / 100
            case "ITYPE":
                guard arguments.count == 1, let value = try scalarArgument(arguments[0], sheet: sheet),
                      let id = Int(exactly: value), let type = PredictionIntervalKind(rawValue: id) else {
                    throw AtLine(number: clause.number, detail: "Укажите ITYPE -1, 0 или 1.")
                }
                interval = type
            case "TPREDICTION", "NODEFAULT":
                guard arguments.isEmpty else { throw error }
            default:
                guard let output = statistic[keyword],
                      (output.kind != .prediction && output.kind != .originalPrediction) || fit.hasPredictionIntervals,
                      !keyword.hasPrefix("B") || fit.hasResponseTransform else { throw error }
                let destinations = arguments.flatMap { token in
                    token.quoted ? [token] : token.value.split(separator: ",").map { Token(value: String($0)) }
                }
                guard destinations.count == output.count else { throw error }
                outputs[output.kind] = destinations
            }
        }
        let batch: GeneralizedPredictionBatch
        if let ids {
            guard weights.isEmpty else { throw SigmaError.invalid("Для CPREDICTORS используйте CWEIGHT.") }
            guard covariateIDs == nil || ids.count == factorCount else {
                throw SigmaError.invalid("Укажите столбцы ковариат один раз.")
            }
            let given = ids.map(Optional.some)
            let full = ids.count == fit.predictors.count ? given : combine(given, covariateIDs?.map(Optional.some) ?? covariateOrder.map { _ in nil })
            batch = try fit.predict(in: sheet, columnIDs: full, defaults: defaults, weightColumn: weightColumn,
                                    confidence: confidence, interval: interval, cancellation: cancellation)
        } else {
            guard !scenarios.isEmpty else { throw SigmaError.invalid("Выберите CPREDICTORS или KPREDICTORS.") }
            guard weightColumn == nil else { throw SigmaError.invalid("Для KPREDICTORS используйте KWEIGHT.") }
            guard covariateIDs == nil, covariateScenarios.isEmpty ||
                    (covariateScenarios.count == scenarios.count && scenarios.allSatisfy({ $0.count == factorCount })) else {
                throw SigmaError.invalid("Укажите один набор ковариат для каждого сценария.")
            }
            let full = scenarios.enumerated().map { index, values in
                if values.count == fit.predictors.count { return values }
                return combine(values, covariateScenarios.isEmpty ? covariateOrder : covariateScenarios[index])
            }
            batch = try fit.predict(in: sheet, scenarios: full, weights: weights,
                                    confidence: confidence, interval: interval, cancellation: cancellation)
        }
        let report = batch.report(in: sheet, model: source)
        let destinations = Statistic.allCases.flatMap { outputs[$0] ?? [] }
        let output = batch.columns(for: Set(outputs.keys), usedNames: [], includeMissingSide: true)
        let stored = destinations.isEmpty ? [] : try store(output, in: &sheet, at: destinations[...])
        return (seen.contains("NODEFAULT") && !seen.contains("TPREDICTION") ? [] : [report], stored.last)
    }

    private static func predictMixed(_ command: Command, sheet: inout Worksheet, model: MixedEffectsModel.PredictionModel,
                                     cancellation: () throws -> Void) throws -> ([AnalysisRun], String?) {
        let factors = model.variables.filter { $0.kind != .covariate }
        let covariates = model.variables.filter { $0.kind == .covariate }
        var predictors: [Column]?, covariateColumns: [Column]?, weightColumn: Column?
        var settings: [[Cell]] = [], covariateValues: [[Cell]] = []
        var weightCount = 0
        var confidence = 0.95, interval = PredictionIntervalKind.twoSided
        var seen = Set<String>(), outputs: [(String, [Token])] = []
        let fields = ["PFITS", "PSEFITS", "DFCI", "DFPI", "CLIMITS", "PLIMITS"]
        let statistics = fields + fields.map { "C" + $0 }
        let tables = ["NODEFAULT", "TPREDICTION", "TCPREDICTION", "TMODEL"]
        let keywords = statistics + tables + ["CPREDICTORS", "KPREDICTORS", "CCOVARIATES", "KCOVARIATES", "CWEIGHT", "KWEIGHT",
                                             "CONFIDENCE", "ITYPE"]
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Проверьте подкоманду \(clause.verb) для прогноза смешанной модели.")
            let args = Array(clause.tokens.dropFirst())
            let verb = clause.verb == "CDFPIC" ? "CDFPI" : clause.verb
            guard clause.tokens.first?.quoted == false,
                  let key = keywords.first(where: { $0 == verb }) ?? keywords.first(where: { $0.prefix(4) == verb }),
                  seen.insert(key).inserted || ["KPREDICTORS", "KCOVARIATES", "KWEIGHT"].contains(key) else { throw error }
            switch key {
            case "CPREDICTORS", "CCOVARIATES", "CWEIGHT":
                let columns = try expandColumns(args).map { try column($0, in: sheet) }
                let count = key == "CPREDICTORS" ? factors.count : key == "CCOVARIATES" ? covariates.count : 1
                guard count > 0, columns.count == count, key == "CPREDICTORS" || columns.allSatisfy({ $0.kind != .text }) else { throw error }
                if key == "CPREDICTORS" { predictors = columns }
                if key == "CCOVARIATES" { covariateColumns = columns }
                if key == "CWEIGHT" { weightColumn = columns.first }
            case "KPREDICTORS":
                guard args.count == factors.count else { throw error }
                settings.append(try zip(args, factors).map { token, factor in
                    if let index = try SessionCalculator.constantID(token), let value = sheet.resolvedConstant(index)?.cell { return value }
                    if let value = token.number, value.isFinite { return .number(value) }
                    if token.quoted { return .text(token.value) }
                    if token.value == "*", factor.kind == .random { return .missing }
                    throw error
                })
            case "KCOVARIATES":
                guard !covariates.isEmpty, args.count == covariates.count else { throw error }
                covariateValues.append(try args.map { token in
                    guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw error }
                    return .number(value)
                })
            case "KWEIGHT", "CONFIDENCE", "ITYPE":
                guard args.count == 1, let value = try scalarArgument(args[0], sheet: sheet), value.isFinite else { throw error }
                if key == "ITYPE" {
                    guard let id = Int(exactly: value), let type = PredictionIntervalKind(rawValue: id) else { throw error }
                    interval = type
                } else if key == "CONFIDENCE" {
                    guard value > 0, value < 100 else { throw error }
                    confidence = value / 100
                } else {
                    guard value > 0 else { throw error }
                    weightCount += 1
                }
            default:
                if tables.contains(key) {
                    guard args.isEmpty else { throw error }
                } else {
                    let destinations = args.flatMap { token in
                        token.quoted ? [token] : token.value.split(separator: ",").map { Token(value: String($0)) }
                    }
                    guard destinations.count == (key.hasSuffix("LIMITS") ? 2 : 1) else { throw error }
                    outputs.append((key, destinations))
                }
            }
        }
        let scenarios: [MixedEffectsModel.PredictionScenario], count: Int
        if let predictors {
            guard settings.isEmpty, covariateValues.isEmpty, weightCount == 0 else {
                throw SigmaError.invalid("Используйте столбцы или константы для всех условий прогноза.")
            }
            let columns = predictors + (covariateColumns ?? [])
            let variables = factors + (covariateColumns == nil ? [] : covariates)
            count = columns.map(\.dataRowCount).max() ?? 0
            if let weightColumn, weightColumn.dataRowCount != count {
                throw SigmaError.invalid("Длина столбца весов должна соответствовать числу условий.")
            }
            scenarios = try (0..<count).compactMap { row in
                try cancellation()
                let cells = columns.map { $0.values[row] }
                guard !zip(variables, cells).contains(where: { $0.kind != .random && $1 == .missing }) else { return nil }
                return .init(values: Dictionary(uniqueKeysWithValues: zip(variables.map(\.id), cells)), sourceRow: row + 1)
            }
        } else {
            guard !settings.isEmpty, covariateColumns == nil, weightColumn == nil,
                  covariateValues.isEmpty || covariateValues.count == settings.count,
                  weightCount == 0 || weightCount == settings.count else {
                throw SigmaError.invalid("Для PREDICT укажите CPREDICTORS или KPREDICTORS и соответствующие ковариаты.")
            }
            count = settings.count
            let ids = (factors + (covariateValues.isEmpty ? [] : covariates)).map(\.id)
            scenarios = settings.enumerated().map { row, values in
                .init(values: Dictionary(uniqueKeysWithValues: zip(ids, values + (covariateValues.isEmpty ? [] : covariateValues[row]))))
            }
        }
        guard scenarios.count <= WorkbookReading.maxCells / 18 else { throw Statistics.rangeError }
        var prediction = try model.predict(scenarios, confidence: confidence, interval: interval, cancellation: cancellation)
        var columns: [Column] = [], destinations: [Token] = []
        for (key, targets) in outputs {
            let conditional = !fields.contains(key)
            let statistic = conditional ? String(key.dropFirst()) : key
            for (side, target) in targets.enumerated() {
                var values = Array(repeating: Cell.missing, count: count)
                for (row, item) in prediction.rows.enumerated() {
                    guard let estimate = conditional ? item.conditional : item.marginal else { continue }
                    let value: Double?
                    switch statistic {
                    case "PFITS": value = estimate.value
                    case "PSEFITS": value = estimate.standardError
                    case "DFCI": value = estimate.confidenceDF
                    case "DFPI": value = estimate.predictionDF
                    default:
                        let limits = statistic == "CLIMITS" ? estimate.confidenceInterval : estimate.predictionInterval
                        value = side == 0 ? (interval.includesLower ? limits?.lower : nil) : (interval.includesUpper ? limits?.upper : nil)
                    }
                    values[(item.sourceRow ?? row + 1) - 1] = value.map(Cell.number) ?? .missing
                }
                columns.append(Column(id: key, name: key, kind: .numeric, values: values, storedRowCount: count))
                destinations.append(target)
            }
        }
        let source = sheet
        let stored = destinations.isEmpty ? [] : try store(columns, in: &sheet, at: destinations[...])
        if seen.contains("NODEFAULT") {
            prediction.showMarginal = seen.contains("TPREDICTION")
            prediction.showConditional = seen.contains("TCPREDICTION")
        }
        guard prediction.showMarginal != false || prediction.showConditional != false || seen.contains("TMODEL") else { return ([], stored.last) }
        let report = prediction.report(in: source, model: model, modelTable: seen.contains("TMODEL"),
                                       commands: command.text.components(separatedBy: .newlines))
        return ([report], stored.last)
    }

    private static func modelTerms(_ tokens: [Token], sheet: Worksheet, error: AtLine) throws -> [RegressionTerm] {
        var terms: [[String]] = []
        var cross = false
        for token in tokens {
            if !token.quoted, token.value == "*" {
                guard !cross, !terms.isEmpty else { throw error }
                cross = true
            } else {
                let ids = try expandColumns([token]).map { try column($0, in: sheet).id }
                if cross {
                    guard ids.count == 1 else { throw error }
                    terms[terms.count - 1].append(ids[0])
                    cross = false
                } else { terms += ids.map { [$0] } }
            }
        }
        guard !cross else { throw error }
        return terms.map(RegressionTerm.init)
    }

    private static func parseAlternative(_ command: Command, sheet: Worksheet, allowed: Bool) throws -> Alternative {
        var value = Alternative.twoSided
        for clause in command.subcommands where !clause.tokens.isEmpty {
            guard allowed, !clause.tokens[0].quoted, ["ALTE", "ALTERNATIVE"].contains(clause.verb) else {
                throw AtLine(number: clause.number, detail: "Подкоманда \(clause.verb) недоступна для \(command.main.verb).")
            }
            guard value == .twoSided, clause.tokens.count == 2,
                  let number = try? scalarArgument(clause.tokens[1], sheet: sheet), number == 1 || number == -1 else {
                throw AtLine(number: clause.number, detail: "Укажите ALTERNATIVE один раз со значением 1 или -1.")
            }
            value = number == 1 ? .greater : .less
        }
        return value
    }

    private static func columnBlocks(_ tokens: ArraySlice<Token>) throws -> [[Token]] {
        let invalid = SigmaError.invalid("Заключите каждый блок столбцов в одну пару скобок.")
        var groups: [[Token]] = [], group: [Token]? = nil
        for token in tokens {
            if !token.quoted, token.value == "(" {
                guard group == nil else { throw invalid }
                group = []
            } else if !token.quoted, token.value == ")" {
                guard let block = group, !block.isEmpty else { throw invalid }
                groups.append(try expandColumns(block))
                group = nil
            } else if group != nil {
                group?.append(token)
            } else {
                groups += try expandColumns([token]).map { [$0] }
            }
        }
        guard group == nil else { throw invalid }
        return groups
    }

    private static func formatNumericColumns(_ command: Command, sheet: inout Worksheet) throws {
        let targets = try expandColumns(Array(command.main.tokens.dropFirst()))
        let clauses = command.subcommands.filter { !$0.tokens.isEmpty }
        guard !targets.isEmpty, let mode = clauses.first else {
            throw SigmaError.invalid("Для FNUMERIC укажите столбцы и формат AUTO, FIXED, EXPONENTIAL, CURRENCY или PERCENTAGE.")
        }
        func integer(_ line: SessionSyntax.Line, range: ClosedRange<Int>) throws -> Int {
            guard line.tokens.count == 2, let value = try scalarArgument(line.tokens[1], sheet: sheet),
                  let number = Int(exactly: value), range.contains(number) else {
                throw AtLine(number: line.number, detail: "Для " + line.verb + " укажите целое число от " + String(range.lowerBound) + " до " + String(range.upperBound) + ".")
            }
            return number
        }
        var places: Int?
        var notation: Column.NumericNotation?
        var currency: Column.CurrencyFormat?
        switch mode.verb {
        case "AUTO" where mode.tokens.count == 1 && clauses.count == 1: break
        case "FIXED", "FIXE", "EXPONENTIAL", "EXPO", "PERCENTAGE", "PERC":
            guard clauses.count == 1 else { throw SigmaError.invalid("После формата укажите только число десятичных знаков.") }
            if mode.verb.hasPrefix("EXPO") { notation = .exponential }
            if mode.verb.hasPrefix("PERC") { notation = .percentage }
            places = notation == .exponential && mode.tokens.count == 1 ? 2 : try integer(mode, range: 0...16)
        case "CURRENCY", "CURR":
            var format = Column.CurrencyFormat(locale: .current)
            if mode.tokens.count > 1 { format.decimals = try integer(mode, range: 0...30) }
            var seen = Set<String>()
            for option in clauses.dropFirst() {
                let key = String(option.verb.prefix(4))
                guard seen.insert(key).inserted else { throw AtLine(number: option.number, detail: "Повтор параметра " + option.verb) }
                switch option.verb {
                case "SYMBOL", "SYMB":
                    guard option.tokens.count == 2, option.tokens[1].quotedTextValue else {
                        throw AtLine(number: option.number, detail: "Для SYMBOL укажите символ валюты в двойных кавычках.")
                    }
                    format.symbol = option.tokens[1].value
                case "NEGATIVE", "NEGA": format.negativeSign = try integer(option, range: 1...2) == 1
                default: throw AtLine(number: option.number, detail: "Для CURRENCY доступны SYMBOL и NEGATIVE.")
                }
            }
            currency = format
        default: throw AtLine(number: mode.number, detail: "Для FNUMERIC доступны AUTO, FIXED, EXPONENTIAL, CURRENCY и PERCENTAGE.")
        }
        let ids = Set(try targets.map { try column($0, in: sheet).id })
        for index in sheet.columns.indices where ids.contains(sheet.columns[index].id) {
            guard sheet.columns[index].kind == .numeric else { throw SigmaError.invalid("Для FNUMERIC выберите числовые столбцы.") }
            sheet.columns[index].numericNotation = notation
            sheet.columns[index].fixedDecimalPlaces = places
            sheet.columns[index].currencyFormat = currency
        }
    }

    private static func applyConditionalFormat(_ command: Command, sheet: inout Worksheet) throws {
        let arguments = try expandColumns(Array(command.main.tokens.dropFirst()))
        guard !arguments.isEmpty else { throw SigmaError.invalid("Для CFORMAT укажите числовой столбец.") }
        var threshold: Double?
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let error = AtLine(number: clause.number, detail: "Для CFORMAT поддерживаются GT, COLOR 121, TCOLOR 9, NOBOLD, NOITALIC и NOUNDERLINE.")
            guard seen.insert(clause.verb).inserted else { throw error }
            let args = clause.tokens.dropFirst()
            switch clause.verb {
            case "GT", "COLOR", "TCOLOR":
                guard args.count == 1, let token = args.first, let value = try scalarArgument(token, sheet: sheet) else { throw error }
                if clause.verb == "GT" { threshold = value }
                else if value != (clause.verb == "COLOR" ? 121 : 9) { throw error }
            case "NOBOLD", "NOITALIC", "NOUNDERLINE":
                guard args.isEmpty else { throw error }
            default: throw error
            }
        }
        guard let threshold, seen.contains("COLOR"), seen.contains("TCOLOR") else {
            throw SigmaError.invalid("Для светло-зелёной подсветки укажите GT, COLOR 121 и TCOLOR 9.")
        }
        let ids = Set(try arguments.map { try column($0, in: sheet).id })
        for index in sheet.columns.indices where ids.contains(sheet.columns[index].id) {
            guard !sheet.columns[index].hasConditionalFormatting else {
                throw SigmaError.invalid("На столбце «" + sheet.columns[index].name + "» уже есть правило. Совмещение правил CFORMAT пока недоступно.")
            }
            try sheet.columns[index].setLightGreenHighlightThreshold(threshold)
        }
    }

    private static func setValueOrder(_ command: Command, sheet: inout Worksheet) throws {
        let invalid = SigmaError.invalid("Укажите текстовые столбцы и порядок категорий VORDER.")
        let targets = try expandColumns(Array(command.main.tokens.dropFirst())).map { try column($0, in: sheet) }
        guard !targets.isEmpty, targets.allSatisfy({ $0.kind == .text }) else { throw invalid }
        var order: [Cell]?, worksheetOrder = false
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = Array(line.tokens.dropFirst())
            switch line.verb {
            case "ALPHABETICAL", "ALPH", "WORKSHEET", "WORK":
                guard args.isEmpty else { throw invalid }
                worksheetOrder = line.verb.hasPrefix("WORK")
                order = nil
            case "VALUES", "VALU":
                guard !args.isEmpty else { throw invalid }
                let levels: [Cell]
                if args.count == 1, !args[0].quotedTextValue, let source = try find(args[0], in: sheet) {
                    guard source.kind == .text else { throw invalid }
                    levels = Array(source.values.prefix(source.dataRowCount))
                } else {
                    levels = try args.map { token in
                        if let k = try SessionCalculator.constantID(token), let text = sheet.constants?[k]?.text { return .text(text) }
                        guard token.quoted else { throw invalid }
                        return .text(token.value)
                    }
                }
                guard !levels.isEmpty, Set(levels).count == levels.count, !levels.contains(.missing),
                      !levels.contains(.text("")) else { throw invalid }
                order = levels
                worksheetOrder = false
            default: throw invalid
            }
        }
        let ids = Set(targets.map(\.id))
        for i in sheet.columns.indices where ids.contains(sheet.columns[i].id) {
            sheet.columns[i].levelOrder = order
            if worksheetOrder { sheet.columns[i].worksheetLevelOrder = true }
        }
        sheet.dataRevision = UUID()
    }

    private static func mergeWorksheets(_ command: Command, active: Worksheet, workbook: inout Workbook,
                                        cancellation: () throws -> Void) throws -> AnalysisRun? {
        struct Side {
            let sheet: Worksheet
            var keys: [Column] = [], columns: [Column] = []
            var multiples = true, unmatched = true
        }
        let sideBySide = ["RMERGE", "RMER"].contains(command.main.verb)
        let invalid = SigmaError.invalid("Проверьте листы и параметры команды " + command.main.verb + ".")
        func textArgument(_ token: Token) throws -> String {
            if let k = try SessionCalculator.constantID(token) {
                guard let text = active.constants?[k]?.text else { throw invalid }
                return text
            }
            return token.value
        }
        func resolve(_ label: String) throws -> Worksheet {
            let matches = workbook.sheets.filter { $0.name.caseInsensitiveCompare(label) == .orderedSame }
            guard matches.count == 1, let sheet = matches.first else { throw invalid }
            return sheet
        }
        var sides: [Side] = [], name: String?, missings = false
        if sideBySide {
            sides = try command.main.tokens.dropFirst().map { Side(sheet: try resolve(textArgument($0))) }
            guard sides.count >= 2, Set(sides.map { $0.sheet.id }).count == sides.count else { throw invalid }
        } else if command.main.tokens.count != 1 { throw invalid }
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = Array(line.tokens.dropFirst())
            guard !sideBySide || line.verb == "NAME" else { throw invalid }
            switch line.verb {
            case "NAME", "WORKSHEET", "WORK":
                guard args.count == 1 else { throw invalid }
                let label = try textArgument(args[0])
                if line.verb == "NAME" {
                    guard name == nil, !label.isEmpty else { throw invalid }
                    name = label
                } else {
                    let sheet = try resolve(label)
                    guard sides.count < 2, sides.first?.sheet.id != sheet.id else { throw invalid }
                    sides.append(Side(sheet: sheet))
                }
            case "MISSINGS", "MISS": guard args.isEmpty, !missings else { throw invalid }; missings = true
            default:
                guard let i = sides.indices.last else { throw invalid }
                switch line.verb {
                case "BY", "INCLUDE", "INCL":
                    let cols = try expandColumns(args).map { try column($0, in: sides[i].sheet) }
                    guard !cols.isEmpty, Set(cols.map(\.id)).count == cols.count else { throw invalid }
                    if line.verb == "BY" {
                        guard sides[i].keys.isEmpty else { throw invalid }
                        sides[i].keys = cols
                    } else {
                        guard sides[i].columns.isEmpty else { throw invalid }
                        sides[i].columns = cols
                    }
                case "NOMULTIPLES", "NOMU": guard args.isEmpty, sides[i].multiples else { throw invalid }; sides[i].multiples = false
                case "NOUNMATCHED", "NOUN": guard args.isEmpty, sides[i].unmatched else { throw invalid }; sides[i].unmatched = false
                default: throw invalid
                }
            }
        }
        guard sides.count >= 2, sides[0].keys.count == sides[1].keys.count else { throw invalid }
        for (a,b) in zip(sides[0].keys, sides[1].keys) {
            guard a.kind == b.kind, a.kind != .text || a.levelOrder ?? [] == b.levelOrder ?? [] else { throw invalid }
        }
        var excluded: [String] = []
        var groups = Array(repeating: [[Cell]: [Int]](), count: 2)
        for i in sides.indices {
            let side = sides[i]
            let selected = side.columns.isEmpty ? side.sheet.columns : side.columns
            if let n = side.keys.first?.dataRowCount {
                guard side.keys.allSatisfy({ $0.dataRowCount == n }) else { throw invalid }
                sides[i].columns = selected.filter { $0.dataRowCount == n }
                excluded += selected.filter { $0.dataRowCount != n }.map { side.sheet.name + " · " + $0.name }
                for row in 0..<n {
                    if row.isMultiple(of: 256) { try cancellation() }
                    let key = side.keys.map { $0.values[row] }
                    if !missings && key.contains(.missing) { continue }
                    if side.multiples || groups[i][key] == nil { groups[i][key, default: []].append(row) }
                }
            } else {
                guard !missings, side.multiples, side.unmatched else { throw invalid }
                sides[i].columns = selected
            }
        }
        let columns = sides.flatMap(\.columns)
        guard (1...2048).contains(columns.count) else { throw invalid }
        let limit = WorkbookReading.maxCells / columns.count
        var pairs: [(Int?, Int?)] = []
        let keyed = !sides[0].keys.isEmpty
        if keyed {
            let keys = Array(Set(groups[0].keys).union(groups[1].keys))
            let sortColumns = sides[0].keys.enumerated().map { i, col in
                var result = col
                result.levelOrder = col.levelOrder
                result.values = keys.map { $0[i] }
                return result
            }
            for index in Worksheet.sortedRowIndices(count: keys.count, keys: sortColumns, descending: []) {
                try cancellation()
                let a = groups[0][keys[index]] ?? [], b = groups[1][keys[index]] ?? []
                if a.isEmpty && !sides[1].unmatched || b.isEmpty && !sides[0].unmatched { continue }
                guard max(1,a.count) <= (limit - pairs.count) / max(1,b.count) else { throw invalid }
                if a.isEmpty { pairs += b.map { (nil,$0) } }
                else if b.isEmpty { pairs += a.map { ($0,nil) } }
                else {
                    for row in a {
                        try cancellation()
                        pairs += b.map { (row,$0) }
                    }
                }
            }
        }
        let height = keyed ? pairs.count : columns.map(\.dataRowCount).max() ?? 0
        guard height <= limit else { throw invalid }
        let counts = Dictionary(grouping: columns, by: { $0.name.lowercased() }).mapValues(\.count)
        var output: [Column] = [], used = Set<String>()
        for (i, side) in sides.enumerated() {
            for col in side.columns {
                try cancellation()
                var result = col
                result.id = "C" + String(output.count + 1)
                let base = counts[col.name.lowercased()] == 1 ? col.name : col.name + ":" + side.sheet.name
                result.name = base
                var suffix = 1
                while !used.insert(result.name.lowercased()).inserted { suffix += 1; result.name = base + "_" + String(suffix) }
                if keyed {
                    result.values = pairs.map { (i == 0 ? $0.0 : $0.1).map { col.values[$0] } ?? .missing }
                    result.storedRowCount = height
                } else {
                    let n = col.dataRowCount
                    result.values = Array(col.values.prefix(n)) + Array(repeating: .missing, count: height - n)
                    result.storedRowCount = n
                }
                output.append(result)
            }
        }
        let title = name ?? "Merge Worksheet"
        let id = try workbook.addSheet(name: title, columns: output)
        guard !excluded.isEmpty else { return nil }
        return AnalysisRun(title: "Исключены столбцы другой длины", worksheet: title, worksheetID: id,
                           inputs: excluded, metrics: [AnalysisMetric("Столбцов исключено", Double(excluded.count))])
    }

    private static func stackWorksheets(_ command: Command, active: Worksheet, workbook: inout Workbook,
                                        cancellation: () throws -> Void) throws -> AnalysisRun? {
        let invalid = SigmaError.invalid("Проверьте листы и параметры WSTACK.")
        let sheets = try command.main.tokens.dropFirst().map { token in
            let matches = workbook.sheets.filter { $0.name.caseInsensitiveCompare(token.value) == .orderedSame }
            guard matches.count == 1, let sheet = matches.first else { throw invalid }
            return sheet
        }
        guard sheets.count >= 2, Set(sheets.map(\.id)).count == sheets.count else { throw invalid }
        var append = false, newName: String?, sourceName: String?, summary: Bool?
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = line.tokens.dropFirst()
            switch line.verb {
            case "NEWWS", "NEWW":
                guard !append, newName == nil, args.count <= 1 else { throw invalid }
                newName = ""
                if let token = args.first {
                    if token.quoted { newName = token.value }
                    else if let k = try SessionCalculator.constantID(token), let text = active.constants?[k]?.text { newName = text }
                    else { throw invalid }
                }
            case "APPEND", "APPE": guard !append, newName == nil, args.isEmpty else { throw invalid }; append = true
            case "SOURCE", "SOUR":
                guard sourceName == nil, args.count <= 1 else { throw invalid }
                sourceName = args.first?.value ?? ""
            case "TSUMMARY", "TSUM", "NODEFAULT", "NODE":
                guard args.isEmpty, summary == nil else { throw invalid }
                summary = line.verb.hasPrefix("TSUM")
            default: throw invalid
            }
        }
        guard append || sourceName == nil || sourceName == "" else { throw invalid }
        var output: [Column] = [], offsets: [String: Int] = [:]
        var lengths: [Int] = [], total = 0, usedIDs = Set<String>(), next = 1
        func freeID() -> String {
            while usedIDs.contains("C" + String(next)) { next += 1 }
            let id = "C" + String(next)
            next += 1
            return id
        }
        for (index, sheet) in sheets.enumerated() {
            try cancellation()
            let length = sheet.columns.map(\.dataRowCount).max() ?? 0
            guard length <= WorkbookReading.maxCells - total else { throw invalid }
            lengths.append(length)
            total += length
            var seen = Set<String>()
            for col in sheet.columns {
                let key = col.name.lowercased()
                guard seen.insert(key).inserted else { throw SigmaError.invalid("На листе «" + sheet.name + "» повторяется имя столбца «" + col.name + "».") }
                if let existing = offsets[key] {
                    guard col.kind == output[existing].kind else { throw SigmaError.invalid("В столбце «" + col.name + "» на разных листах различаются типы данных.") }
                } else {
                    var template = col
                    template.id = append && index == 0 ? col.id : freeID()
                    usedIDs.insert(template.id)
                    template.values = []
                    offsets[key] = output.count
                    output.append(template)
                }
            }
        }
        var sourceIndex: Int?
        let hadSource: Bool
        if append, let name = sourceName, !name.isEmpty {
            guard let i = offsets[name.lowercased()], sheets[0].columns.contains(where: { $0.name.lowercased() == name.lowercased() }),
                  output[i].kind == .text else { throw invalid }
            sourceIndex = i
            hadSource = true
        } else {
            hadSource = false
            if !append || sourceName != nil {
                var label = "Source", suffix = 1
                while offsets[label.lowercased()] != nil { suffix += 1; label = "Source_" + String(suffix) }
                sourceIndex = output.count
                output.append(Column(id: freeID(), name: label, kind: .text, values: []))
            }
        }
        let height = append ? max(sheets[0].rowCount, total) : total
        guard (1...2048).contains(output.count), height <= WorkbookReading.maxCells / output.count else { throw invalid }
        for i in output.indices {
            output[i].values = Array(repeating: .missing, count: height)
            output[i].storedRowCount = 0
        }
        var start = 0
        for (index, sheet) in sheets.enumerated() {
            let end = start + lengths[index]
            for col in sheet.columns {
                try cancellation()
                guard let i = offsets[col.name.lowercased()] else { throw invalid }
                let n = col.dataRowCount
                if n > 0 {
                    if append && index > 0 { try sheets[0].requireUnassigned(output[i].id) }
                    output[i].values.replaceSubrange(start..<(start + n), with: col.values.prefix(n))
                    output[i].storedRowCount = start + n
                }
            }
            if let i = sourceIndex, !hadSource || index > 0, end > start {
                if hadSource { try sheets[0].requireUnassigned(output[i].id) }
                output[i].values.replaceSubrange(start..<end, with: repeatElement(.text(sheet.name), count: end - start))
                output[i].storedRowCount = end
            }
            start = end
        }
        let dest: Worksheet
        if append {
            var master = sheets[0]
            master.columns = output
            master.rowCount = height
            master.dataRevision = UUID()
            try workbook.replaceSheet(master, cancellation: cancellation)
            guard let updated = workbook.sheets.first(where: { $0.id == master.id }) else { throw invalid }
            dest = updated
        } else {
            var name = newName ?? ""
            if name.isEmpty {
                var i = workbook.sheets.count + 1
                repeat { name = "Лист " + String(i); i += 1 } while workbook.sheets.contains(where: { $0.name == name })
            }
            _ = try workbook.addSheet(name: name, columns: output)
            dest = workbook.sheets[workbook.sheets.count - 1]
        }
        guard summary != false else { return nil }
        return AnalysisRun(title: "Объединение листов по строкам", worksheet: dest.name, worksheetID: dest.id,
                           worksheetRevision: dest.dataRevision, inputs: sheets.map(\.name),
                           metrics: zip(sheets, lengths).map { AnalysisMetric($0.name, Double($1)) })
    }

    private static func stackColumns(_ command: Command, source: Worksheet, workbook: inout Workbook,
                                     cancellation: () throws -> Void) throws {
        let invalid = SigmaError.invalid("Проверьте блоки, типы столбцов и назначения STACK.")
        var groups = try columnBlocks(command.main.tokens.dropFirst())
        var sheetName: String?, subscriptTarget: Token?, useNames = false
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = line.tokens.dropFirst()
            switch line.verb {
            case "NEWWS", "NEWW":
                guard sheetName == nil, args.count <= 1 else { throw invalid }
                sheetName = ""
                if let name = args.first {
                    if name.quoted { sheetName = name.value }
                    else if let k = try SessionCalculator.constantID(name), let text = source.constants?[k]?.text { sheetName = text }
                    else { throw invalid }
                }
            case "SUBSCRIPTS", "SUBS":
                guard subscriptTarget == nil, args.count == 1 else { throw invalid }
                subscriptTarget = args.first
            case "USENAMES", "USEN":
                guard !useNames, args.isEmpty else { throw invalid }
                useNames = true
            default: throw invalid
            }
        }
        guard !groups.isEmpty else { throw invalid }
        let targets = sheetName == nil ? groups.removeLast() : []
        // The single-column form also accepts its input list in one pair of parentheses.
        if groups.count == 1, targets.count <= 1 { groups = groups[0].map { [$0] } }
        guard let width = groups.first?.count, width > 0, groups.allSatisfy({ $0.count == width }),
              sheetName == nil ? targets.count == width : subscriptTarget == nil else { throw invalid }
        let labels = sheetName != nil || subscriptTarget != nil
        guard !useNames || labels else { throw invalid }
        var draft = source
        var ids = try targets.map { try destination($0, in: &draft, allowBareName: true) }
        if let subscriptTarget { ids.append(try destination(subscriptTarget, in: &draft, allowBareName: true)) }
        guard Set(ids).count == ids.count else { throw invalid }
        let count = sheetName == nil ? draft.columns.count : width + (labels ? 1 : 0)
        guard (1...2048).contains(count) else { throw invalid }
        let limit = WorkbookReading.maxCells / count
        var output: [Column] = [], indices: [Cell] = []
        for (index, tokens) in groups.enumerated() {
            try cancellation()
            let cols = try tokens.map { token -> Column in
                if let col = try find(token, in: source) { return col }
                let cell: Cell
                if let n = token.number, n.isFinite { cell = .number(n) }
                else if let k = try SessionCalculator.constantID(token), let saved = source.resolvedConstant(k) { cell = saved.cell }
                else { throw invalid }
                let kind: Column.Kind = if case .text = cell { .text } else { .numeric }
                return Column(id: "", name: token.value, kind: kind, values: [cell])
            }
            let rows = cols.map(\.dataRowCount).max() ?? 0
            if output.isEmpty {
                output = cols.enumerated().map { offset, col in
                    var result = col
                    result.id = "C" + String(offset + 1)
                    result.values = []
                    result.storedRowCount = 0
                    return result
                }
            }
            guard rows <= limit - output[0].values.count else { throw invalid }
            for (offset, col) in cols.enumerated() {
                guard output[offset].kind == col.kind else { throw invalid }
                let n = min(col.dataRowCount, col.values.count)
                output[offset].values.append(contentsOf: col.values.prefix(n))
                output[offset].values.append(contentsOf: repeatElement(.missing, count: rows - n))
                output[offset].storedRowCount = output[offset].values.count
            }
            if labels {
                let label: Cell = useNames ? .text(cols[0].name) : .number(Double(index + 1))
                indices.append(contentsOf: repeatElement(label, count: rows))
            }
        }
        if labels {
            output.append(Column(id: "C" + String(width + 1), name: "Subscripts", kind: useNames ? .text : .numeric, values: indices))
        }
        if var name = sheetName {
            var i = workbook.sheets.count + 1
            if name.isEmpty {
                repeat { name = "Лист " + String(i); i += 1 } while workbook.sheets.contains(where: { $0.name == name })
            }
            _ = try workbook.addSheet(name: name, columns: output)
        } else {
            try draft.storeAnalysisColumns(output, replacing: ids)
            try workbook.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
        }
    }

    private static func unstackColumns(_ command: Command, source: Worksheet, workbook: inout Workbook,
                                       cancellation: () throws -> Void) throws {
        let invalid = SigmaError.invalid("Проверьте исходные столбцы, индексы и назначения UNSTACK.")
        let blocks = try columnBlocks(command.main.tokens.dropFirst())
        guard let first = blocks.first else { throw invalid }
        let inputs = try first.map { try column($0, in: source) }
        let targets = blocks.dropFirst()
        var keys: [Column] = [], sheetName: String?, after = false, named = false, missings = false
        for line in command.subcommands where !line.tokens.isEmpty {
            let args = Array(line.tokens.dropFirst())
            switch line.verb {
            case "SUBSCRIPTS", "SUBS":
                guard keys.isEmpty, !args.isEmpty else { throw invalid }
                keys = try expandColumns(args).map { try column($0, in: source) }
            case "VARNAMES", "VARN": guard !named, args.isEmpty else { throw invalid }; named = true
            case "MISSINGS", "MISS": guard !missings, args.isEmpty else { throw invalid }; missings = true
            case "AFTER", "AFTE": guard !after, sheetName == nil, args.isEmpty else { throw invalid }; after = true
            case "NEWWS", "NEWW":
                guard !after, sheetName == nil, args.count <= 1 else { throw invalid }
                sheetName = ""
                if let token = args.first {
                    if token.quoted { sheetName = token.value }
                    else if let id = try SessionCalculator.constantID(token), let text = source.constants?[id]?.text { sheetName = text }
                    else { throw invalid }
                }
            default: throw invalid
            }
        }
        guard targets.isEmpty == (after || sheetName != nil), targets.allSatisfy({ $0.count == inputs.count }),
              !missings || !keys.isEmpty else { throw invalid }
        let n = (inputs + keys).map(\.dataRowCount).max() ?? 0
        let order = keys.isEmpty ? Array(0..<n) : Worksheet.sortedRowIndices(count: n, keys: keys, descending: [])
        var groups: [[Int]] = [], previous: [Cell]?
        for row in order {
            if row.isMultiple(of: 256) { try cancellation() }
            let key = keys.map { $0.values[row] }
            if !missings && key.contains(.missing) { continue }
            if keys.isEmpty || key != previous {
                guard groups.count < (targets.isEmpty ? 2048 : targets.count) else { throw invalid }
                groups.append([])
                previous = key
            }
            groups[groups.count - 1].append(row)
        }
        guard let height = groups.map(\.count).max(), targets.isEmpty || targets.count == groups.count else { throw invalid }
        var draft = source
        var output: [Column] = [], ids: [String] = []
        var destinations = Set<String>()
        var nextID = after ? (source.columns.compactMap { columnNumber($0.id) }.max() ?? 0) + 1 : 1
        for (groupIndex, rows) in groups.enumerated() {
            try cancellation()
            let label = keys.isEmpty ? "Row" + String(rows[0] + 1) : keys.map {
                let cell = $0.values[rows[0]]
                return cell == .missing ? "*" : $0.displayText(for: cell)
            }.joined(separator: "_")
            for (offset, input) in inputs.enumerated() {
                var id: String
                if targets.isEmpty {
                    try validateColumnNumber(nextID)
                    id = "C" + String(nextID)
                    nextID += 1
                    if after { try draft.addColumn(id: id, name: id, kind: input.kind) }
                } else {
                    let target = targets[targets.startIndex + groupIndex][offset]
                    if let k = try SessionCalculator.constantID(target) {
                        id = "K" + String(k)
                        guard rows.count == 1, destinations.insert(id).inserted else { throw invalid }
                        try draft.storeValue(.init(cells: [input.values[rows[0]]], kind: input.kind, isScalar: true), at: id)
                        continue
                    }
                    id = try destination(target, in: &draft, allowBareName: true)
                }
                guard destinations.insert(id).inserted, height <= WorkbookReading.maxCells / (output.count + 1) else { throw invalid }
                var col = input
                col.id = id
                col.name = named ? input.name + "_" + label : id
                col.values = rows.map { input.values[$0] } + Array(repeating: .missing, count: height - rows.count)
                col.storedRowCount = rows.count
                output.append(col)
                ids.append(id)
            }
        }
        if var name = sheetName {
            if name.isEmpty {
                var i = workbook.sheets.count + 1
                repeat { name = "Лист " + String(i); i += 1 } while workbook.sheets.contains(where: { $0.name == name })
            }
            _ = try workbook.addSheet(name: name, columns: output)
        } else {
            if !output.isEmpty { try draft.storeAnalysisColumns(output, replacing: ids) }
            if named {
                for col in output { try draft.renameColumn(id: col.id, name: col.name) }
            }
            try workbook.replaceSheet(draft, preservingRevisionWhenAppending: true, cancellation: cancellation)
        }
    }

    private static func stackRows(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> [Column] {
        let invalid = SigmaError.invalid("Проверьте исходные столбцы и назначения ROWTOC.")
        let args = try expandColumns(Array(command.main.tokens.dropFirst()))
        guard args.count >= 2, args.count <= 2049, let target = args.last else { throw invalid }
        let inputs = try args.dropLast().map { try column($0, in: sheet) }
        let first = inputs[0]
        guard inputs.allSatisfy({ $0.kind == first.kind }) else { throw SigmaError.invalid("Для укладки выберите столбцы одного типа.") }
        var expand: [Column] = [], extraTargets: [Token] = [], rowIndex: Token?, colIndex: Token?
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let key = String(clause.verb.prefix(4))
            guard !clause.tokens[0].quoted, seen.insert(key).inserted else { throw invalid }
            let tokens = try expandColumns(Array(clause.tokens.dropFirst()))
            guard !tokens.isEmpty else { throw invalid }
            switch clause.verb {
            case "EXPAND", "EXPA": expand = try tokens.map { try column($0, in: sheet) }
            case "EXSTORE", "EXST": extraTargets = tokens
            case "SUBSCRIPTS", "SUBS": guard tokens.count == 1 else { throw invalid }; rowIndex = tokens[0]
            case "CSUBS", "CSUB": guard tokens.count == 1 else { throw invalid }; colIndex = tokens[0]
            default: throw invalid
            }
        }
        let rows = inputs.map(\.dataRowCount).max() ?? 0
        guard rows > 0, expand.count == extraTargets.count, expand.allSatisfy({ $0.dataRowCount <= rows }) else { throw invalid }
        let targets = [target] + [rowIndex, colIndex].compactMap { $0 } + extraTargets
        let ids = try targets.map { try destination($0, in: &sheet, allowBareName: true) }
        guard Set(ids).count == ids.count, rows <= WorkbookReading.maxCells / sheet.columns.count / inputs.count else { throw invalid }
        var output = [first]
        if rowIndex != nil { output.append(Column(id: "", name: "", kind: .numeric, values: [])) }
        if colIndex != nil { output.append(Column(id: "", name: "", kind: .text, values: [])) }
        output += expand
        let count = rows * inputs.count
        for i in output.indices {
            output[i].id = ids[i]
            output[i].values = []
            output[i].values.reserveCapacity(count)
            output[i].storedRowCount = count
        }
        for row in 0..<rows {
            if row.isMultiple(of: 256) { try cancellation() }
            for input in inputs {
                output[0].values.append(row < input.values.count ? input.values[row] : .missing)
                var i = 1
                if rowIndex != nil { output[i].values.append(.number(Double(row + 1))); i += 1 }
                if colIndex != nil { output[i].values.append(.text(input.name)); i += 1 }
                for (offset, col) in expand.enumerated() {
                    output[i + offset].values.append(row < col.values.count ? col.values[row] : .missing)
                }
            }
        }
        return output
    }

    private static func subsetWorksheet(_ command: Command, source: Worksheet, workbook: inout Workbook,
                                        cancellation: () throws -> Void) throws {
        let invalid = SigmaError.invalid("Для SUBSET укажите INCLUDE или EXCLUDE и условия отбора строк.")
        guard command.main.tokens.count == 1 else { throw invalid }
        let count = source.rowCount
        var include: Bool?, selector: SessionSyntax.Line?, name: String?
        var columns: [Column]?, conditionColumn: Column?, matrices: [Int]?
        var copyConstants = true, equalLength = false, includeMissing = false

        func positive(_ token: Token) throws -> Int {
            guard let number = try scalarArgument(token, sheet: source), let value = Int(exactly: number),
                  value > 0 else { throw invalid }
            return value
        }

        func matchingRows(_ line: SessionSyntax.Line) throws -> IndexSet {
            let args = Array(line.tokens.dropFirst())
            var rows = IndexSet()
            switch line.verb {
            case "ROWS":
                guard !args.isEmpty else { throw invalid }
                for token in args {
                    guard !token.quoted else { throw invalid }
                    let stepParts = token.value.split(separator: "/", omittingEmptySubsequences: false)
                    guard stepParts.count <= 2 else { throw invalid }
                    let bounds = stepParts[0].split(separator: ":", omittingEmptySubsequences: false)
                    guard (1...2).contains(bounds.count), stepParts.count == 1 || bounds.count == 2 else { throw invalid }
                    let first = try positive(Token(value: String(bounds[0])))
                    let last = try bounds.count == 2 ? positive(Token(value: String(bounds[1]))) : first
                    let step = try stepParts.count == 2 ? positive(Token(value: String(stepParts[1]))) : 1
                    guard first <= last else { throw invalid }
                    if first <= count {
                        if step == 1 { rows.insert(integersIn: (first - 1)..<min(last, count)) }
                        else {
                            for (index, row) in stride(from: first - 1, to: min(last, count), by: min(step, count)).enumerated() {
                                if index.isMultiple(of: 1024) { try cancellation() }
                                rows.insert(row)
                            }
                        }
                    }
                }
            case "ROWLE", "ROWGE", "ROWBETWEEN":
                let between = line.verb == "ROWBETWEEN"
                guard args.count == (between ? 2 : 1) else { throw invalid }
                let boundary = try positive(args[0])
                let first = line.verb == "ROWLE" ? 1 : boundary
                let last = try between ? positive(args[1]) : (line.verb == "ROWLE" ? boundary : max(count, first))
                guard first <= last else { throw invalid }
                if first <= count { rows.insert(integersIn: (first - 1)..<min(last, count)) }
            case "CFORMAT":
                guard args.count == 1 else { throw invalid }
                let input = try column(args[0], in: source)
                guard let threshold = input.lightGreenHighlightThreshold else {
                    throw SigmaError.invalid("Для отбора по форматированию выберите столбец с поддерживаемым правилом светло-зелёной подсветки.")
                }
                conditionColumn = input
                for (row, cell) in input.values.prefix(count).enumerated() {
                    if row.isMultiple(of: 1024) { try cancellation() }
                    if let value = cell.number, value > threshold { rows.insert(row) }
                }
            case "WHERE":
                guard args.count == 1, args[0].quoted, (1...1024).contains(args[0].value.count) else { throw invalid }
                let mask = try SessionCalculator.evaluateFormula(args[0].value, in: source, cancellation: cancellation)
                guard mask.kind == .numeric else { throw invalid }
                for row in 0..<count {
                    if row.isMultiple(of: 1024) { try cancellation() }
                    if let number = mask.element(at: row).number, number != 0 { rows.insert(row) }
                }
            default:
                let interval = ["LELE", "LELT", "LTLE", "LTLT"].contains(line.verb)
                let any = line.verb == "ANY"
                guard any ? args.count >= 2 : args.count == (interval ? 3 : 2) else { throw invalid }
                let column = try column(args[interval ? 1 : 0], in: source)
                conditionColumn = column
                let bounds = interval ? [args[0], args[2]] : Array(args.dropFirst())
                let values = try bounds.map { token -> Cell in
                    if column.kind == .text {
                        if token.quoted { return .text(token.value) }
                        if let k = try SessionCalculator.constantID(token), let text = source.constants?[k]?.text { return .text(text) }
                    } else {
                        if let number = try scalarArgument(token, sheet: source) { return .number(number) }
                    }
                    throw invalid
                }
                let op = line.verb
                let textOp = ["BEGINS", "ENDS", "CONTAINS", "NCONTAINS"].contains(op)
                let equality = ["ANY", "EQUALS", "NEQUALS"].contains(op)
                guard textOp ? column.kind == .text : (equality || column.kind != .text) else { throw invalid }
                let lower = values[0].number
                let upper = interval ? values[1].number : nil
                if let lower, let upper, lower > upper { throw invalid }
                let set = Set(values)
                for row in 0..<count {
                    if row.isMultiple(of: 1024) { try cancellation() }
                    let value = row < column.values.count ? column.values[row] : .missing
                    let matched: Bool
                    if value == .missing || value == .text("") {
                        matched = includeMissing
                    } else if equality {
                        matched = set.contains(value) == (op != "NEQUALS")
                    } else if textOp {
                        let text = value.text, pattern = values[0].text
                        switch op {
                        case "BEGINS": matched = text.hasPrefix(pattern)
                        case "ENDS": matched = text.hasSuffix(pattern)
                        case "CONTAINS": matched = text.contains(pattern)
                        default: matched = !text.contains(pattern)
                        }
                    } else if let x = value.number, let lower {
                        switch op {
                        case "LT": matched = x < lower
                        case "LE": matched = x <= lower
                        case "GT": matched = x > lower
                        case "GE": matched = x >= lower
                        default:
                            matched = upper.map { limit in
                                (op.hasPrefix("LE") ? x >= lower : x > lower)
                                    && (op.hasSuffix("LE") ? x <= limit : x < limit)
                            } ?? false
                        }
                    } else { matched = false }
                    if matched { rows.insert(row) }
                }
            }
            return rows
        }

        for line in command.subcommands where !line.tokens.isEmpty {
            let args = Array(line.tokens.dropFirst())
            guard !line.tokens[0].quoted else { throw invalid }
            switch line.verb {
            case "INCLUDE", "EXCLUDE":
                guard args.isEmpty else { throw invalid }
                include = line.verb == "INCLUDE"
            case "MINCLUDE", "MEXCLUDE":
                guard args.isEmpty else { throw invalid }
                includeMissing = line.verb == "MINCLUDE"
            case "NAME":
                guard args.count == 1 else { throw invalid }
                if args[0].quoted { name = args[0].value }
                else if let id = try SessionCalculator.constantID(args[0]), let text = source.constants?[id]?.text { name = text }
                else { throw invalid }
            case "COLUMNS":
                let requested = try expandColumns(args).map { try column($0, in: source) }
                guard !requested.isEmpty, Set(requested.map(\.id)).count == requested.count else { throw invalid }
                columns = requested
            case "MATRICES":
                guard !args.isEmpty else { throw invalid }
                matrices = try args.map {
                    guard let id = try matrixNumber($0, in: source), source.matrices?[id]?.first?.count == count else { throw invalid }
                    return id
                }
                guard Set(matrices ?? []).count == args.count else { throw invalid }
            case "NOMATRICES", "NOCONSTANTS", "EQLN":
                guard args.isEmpty else { throw invalid }
                switch line.verb {
                case "NOMATRICES": matrices = []
                case "NOCONSTANTS": copyConstants = false
                default: equalLength = true
                }
            case "ROWS", "ROWLE", "ROWGE", "ROWBETWEEN", "WHERE", "CFORMAT", "ANY", "EQUALS", "NEQUALS",
                 "LT", "LE", "GT", "GE", "LELE", "LELT", "LTLE", "LTLT", "BEGINS", "ENDS", "CONTAINS", "NCONTAINS":
                selector = line
            default:
                throw SigmaError.invalid("Подкоманда \(line.verb) пока недоступна для SUBSET.")
            }
        }
        guard let include, let selector else { throw invalid }
        let matching = try matchingRows(selector)
        var selected = IndexSet(integersIn: 0..<count)
        if include { selected = matching } else { selected.subtract(matching) }
        guard !selected.isEmpty else { throw SigmaError.invalid("Условию отбора не соответствует ни одна строка.") }

        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = base.isEmpty ? source.name + " · Выборка" : base
        let names = Set(workbook.sheets.map { $0.name.lowercased() })
        var unique = title, suffix = 2
        while names.contains(unique.lowercased()) { unique = title + " (\(suffix))"; suffix += 1 }
        let inputs = columns ?? source.columns.filter { !equalLength || $0.dataRowCount == (conditionColumn?.dataRowCount ?? count) }
        let output = try inputs.map { column in
            try cancellation()
            var copy = column
            copy.values = selected.map { $0 < column.values.count ? column.values[$0] : .missing }
            copy.storedRowCount = selected.count
            return copy
        }
        var result = Worksheet(id: 0, name: unique, rowCount: selected.count, columns: output)
        if copyConstants { result.constants = source.constants }
        let ids = matrices ?? (source.matrices ?? [:]).keys.filter { source.matrices?[$0]?.first?.count == count }.sorted()
        for id in ids {
            try cancellation()
            if let matrix = source.matrices?[id] {
                result.setMatrix(matrix.map { column in selected.map { column[$0] } }, id: id)
                if let label = source.matrixName(id) {
                    if result.matrixIdentities == nil { result.matrixIdentities = [:] }
                    result.matrixIdentities?[id] = .init(name: label, uuid: nil)
                }
            }
        }
        try workbook.appendSheets([result])
    }

    private static func splitWorksheet(_ command: Command, source: Worksheet, workbook: inout Workbook,
                                       cancellation: () throws -> Void) throws {
        let invalid = SigmaError.invalid("Проверьте столбцы группировки и параметры SPLIT.")
        guard command.main.tokens.count == 1 else { throw invalid }
        var keys: [Column] = [], selected: [Column]?, matrices: [Int]?
        var seen = Set<String>()
        for line in command.subcommands where !line.tokens.isEmpty {
            let tokens = Array(line.tokens.dropFirst())
            guard !line.tokens[0].quoted, seen.insert(line.verb).inserted else { throw invalid }
            switch line.verb {
            case "BY", "COLUMNS":
                let cols = try expandColumns(tokens).map { try column($0, in: source) }
                guard !cols.isEmpty, Set(cols.map(\.id)).count == cols.count else { throw invalid }
                if line.verb == "BY" { keys = cols } else { selected = cols }
            case "MATRICES":
                guard matrices == nil, !tokens.isEmpty else { throw invalid }
                matrices = try tokens.map {
                    guard let id = try matrixNumber($0, in: source), source.matrices?[id] != nil else { throw invalid }
                    return id
                }
            case "NOMATRICES":
                guard tokens.isEmpty, matrices == nil else { throw invalid }
                matrices = []
            case "NOCONSTANTS", "MISSINGS": guard tokens.isEmpty else { throw invalid }
            default: throw invalid
            }
        }
        guard let count = keys.first?.dataRowCount, count > 0, keys.allSatisfy({ $0.dataRowCount == count }) else { throw invalid }
        let cols = selected ?? source.columns.filter { $0.dataRowCount == count }
        let mids = matrices ?? (source.matrices ?? [:]).keys.filter { source.matrices?[$0]?.first?.count == count }.sorted()
        guard cols.allSatisfy({ $0.dataRowCount == count }), Set(mids).count == mids.count,
              mids.allSatisfy({ source.matrices?[$0]?.first?.count == count }) else { throw invalid }
        var groups: [[Cell]: [Int]] = [:], order: [[Cell]] = []
        for row in 0..<count {
            if row.isMultiple(of: 1024) { try cancellation() }
            let key = keys.map { $0.values[row] }
            if !seen.contains("MISSINGS") && key.contains(.missing) { continue }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(row)
        }
        guard !order.isEmpty else { throw SigmaError.invalid("На листе нет строк для разделения.") }
        var names = Set(workbook.sheets.map { $0.name.lowercased() })
        var suffixes: [String: Int] = [:]
        let sheets = try order.map { key -> Worksheet in
            try cancellation()
            let rows = groups[key]!
            let base = zip(keys, key).map { col, cell in
                col.name + "=" + (cell == .missing ? "*" : col.displayText(for: cell))
            }.joined(separator: ", ")
            var name = base
            while !names.insert(name.lowercased()).inserted {
                suffixes[base.lowercased(), default: 1] += 1
                name = base + " (" + String(suffixes[base.lowercased()]!) + ")"
            }
            let output = cols.map { input in
                var col = input
                col.values = rows.map { input.values[$0] }
                col.storedRowCount = rows.count
                return col
            }
            var sheet = Worksheet(id: 0, name: name, rowCount: rows.count, columns: output)
            if !seen.contains("NOCONSTANTS") { sheet.constants = source.constants }
            for id in mids {
                if let matrix = source.matrices?[id] {
                    sheet.setMatrix(matrix.map { column in rows.map { column[$0] } }, id: id)
                    if let label = source.matrixName(id) {
                        if sheet.matrixIdentities == nil { sheet.matrixIdentities = [:] }
                        sheet.matrixIdentities?[id] = .init(name: label, uuid: nil)
                    }
                }
            }
            return sheet
        }
        try workbook.appendSheets(sheets)
    }

    private static func deleteRows(_ command: Command, sheet: inout Worksheet) throws {
        let error = SigmaError.invalid("После DELETE укажите номера строк или диапазоны, затем столбцы.")
        guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else { throw error }
        var arguments = command.main.tokens.dropFirst()
        var rows = IndexSet()
        while let token = arguments.first {
            if token.quoted { break }
            let bounds = token.value.split(separator: ":", omittingEmptySubsequences: false)
            guard let first = bounds.first, let start = try scalarArgument(Token(value: String(first)), sheet: sheet) else { break }
            guard bounds.count <= 2, let lower = Int(exactly: start), lower >= 1 else { throw error }
            var upper = lower
            if bounds.count == 2 {
                guard let end = try scalarArgument(Token(value: String(bounds[1])), sheet: sheet),
                      let last = Int(exactly: end), last >= lower else { throw error }
                upper = last
            }
            guard upper <= sheet.rowCount else { throw error }
            rows.insert(integersIn: (lower - 1)..<upper)
            arguments = arguments.dropFirst()
        }
        guard !rows.isEmpty, !arguments.isEmpty else { throw error }
        let ids = try expandColumns(Array(arguments)).map { try column($0, in: sheet).id }
        try sheet.deleteRows(rows, in: ids)
    }

    private static func sortColumns(_ command: Command, source: Worksheet, workbook: inout Workbook,
                                    cancellation: () throws -> Void) throws {
        let invalid = SigmaError.invalid("Проверьте исходные столбцы, ключи и назначение SORT.")
        var inputs = try expandColumns(Array(command.main.tokens.dropFirst()))
        var keys: [Column] = [], descending = Set<String>(), seen = Set<String>()
        var storage: String?, sheetName: String?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            guard seen.insert(clause.verb).inserted else { throw invalid }
            switch clause.verb {
            case "BY", "DESCENDING":
                let columns = try expandColumns(args).map { try column($0, in: source) }
                guard !columns.isEmpty, Set(columns.map(\.id)).count == columns.count else { throw invalid }
                if clause.verb == "BY" { keys = columns } else { descending = Set(columns.map(\.id)) }
            case "UNEQUAL": guard args.isEmpty else { throw invalid }
            case "ORIGINAL", "NEWWS", "AFTER":
                guard storage == nil, args.count <= (clause.verb == "ORIGINAL" ? 0 : 1) else { throw invalid }
                storage = clause.verb
                if let token = args.first {
                    if token.quoted { sheetName = token.value }
                    else if let id = try SessionCalculator.constantID(token) { sheetName = source.constants?[id]?.text }
                    guard let sheetName, !sheetName.isEmpty else { throw invalid }
                }
            default: throw invalid
            }
        }
        var targets: [Token] = []
        if storage == nil {
            guard !inputs.isEmpty, inputs.count.isMultiple(of: 2) else { throw invalid }
            targets = Array(inputs.suffix(inputs.count / 2))
            inputs.removeLast(targets.count)
        }
        let columns = try inputs.isEmpty ? source.columns : inputs.map { try column($0, in: source) }
        guard let first = columns.first else { throw invalid }
        if keys.isEmpty { keys = [first] }
        guard descending.isSubset(of: Set(keys.map(\.id))) else { throw invalid }
        let lengths = (columns + keys).map(\.dataRowCount)
        guard let count = lengths.max(), seen.contains("UNEQUAL") || lengths.allSatisfy({ $0 == count }),
              columns.count <= 2048, count <= WorkbookReading.maxCells / columns.count else { throw invalid }
        try cancellation()
        let rows = Worksheet.sortedRowIndices(count: count, keys: keys, descending: descending)
        let output = try columns.enumerated().map { index, col in
            try cancellation()
            var result = col
            result.id = "C" + String(index + 1)
            result.values = rows.map { col.values[$0] }
            result.storedRowCount = count
            return result
        }
        if storage == "NEWWS" {
            var name = sheetName ?? ""
            if name.isEmpty {
                var index = workbook.sheets.count + 1
                repeat { name = "Лист " + String(index); index += 1 } while workbook.sheets.contains(where: { $0.name == name })
            }
            _ = try workbook.addSheet(name: name, columns: output)
            return
        }
        var draft = source
        if storage == "AFTER" {
            if let sheetName {
                let matches = workbook.sheets.filter { $0.name.caseInsensitiveCompare(sheetName) == .orderedSame }
                guard matches.count == 1, let other = matches.first else { throw invalid }
                draft = other
            }
            try draft.storeAnalysisColumns(output)
        } else {
            let ids = try storage == "ORIGINAL" ? columns.map(\.id) : targets.map { try destination($0, in: &draft, allowBareName: true) }
            guard ids.count == Set(ids).count else { throw invalid }
            try draft.storeAnalysisColumns(output, replacing: ids)
            for (id, col) in zip(ids, columns) {
                if let index = draft.columns.firstIndex(where: { $0.id == id }) {
                    draft.columns[index].levelOrder = col.levelOrder
                    draft.columns[index].currencyFormat = col.currencyFormat
                    draft.columns[index].numericNotation = col.numericNotation
                    draft.columns[index].fixedDecimalPlaces = col.fixedDecimalPlaces
                }
            }
        }
        try workbook.replaceSheet(draft, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true, cancellation: cancellation)
    }

    private static func worksheetInfo(_ command: Command, sheet: Worksheet, manual: Bool,
                                      cancellation: () throws -> Void) throws -> AnalysisRun {
        guard command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
            throw SigmaError.invalid("Команда INFO принимает только список столбцов.")
        }
        let selection = try expandColumns(Array(command.main.tokens.dropFirst()))
        let columns = selection.isEmpty ? sheet.columns : try selection.map { try column($0, in: sheet) }
        var rows: [[Cell]] = []
        for col in columns {
            try cancellation()
            let count = col.dataRowCount
            let present = col.values.prefix(count).reduce(0) { $0 + ($1 == .missing ? 0 : 1) }
            let formula = sheet.formulas?[col.id]
            let type = col.kind == .text ? "T" : (col.kind == .dateSerial ? "D" : "")
            rows.append([.text(type), .text(col.id), .text(col.name), .number(Double(count)),
                         .number(Double(count - present)), .text(formula?.expression ?? ""),
                         .text(formula == nil ? "" : (manual ? "Ручной" : "Автоматический"))])
        }
        var tables = [MinitabProjectTable(section: nil, title: "Столбцы",
                        headers: ["Тип", "Столбец", "Имя", "Строки", "Пропуски", "Формула", "Пересчёт"], rows: rows)]
        if selection.isEmpty {
            if let constants = sheet.constants, !constants.isEmpty {
                let rows: [[Cell]] = constants.sorted { $0.key < $1.key }.map { id, constant in
                    [.text("K\(id)"), .text(constant.name ?? ""), constant.cell]
                }
                tables.append(.init(section: nil, title: "Константы", headers: ["Константа", "Имя", "Значение"], rows: rows))
            }
            if let matrices = sheet.matrices, !matrices.isEmpty {
                let rows: [[Cell]] = matrices.sorted { $0.key < $1.key }.map { id, matrix in
                    [.text("M\(id)"), .text(sheet.matrixName(id) ?? ""), .number(Double(matrix.first?.count ?? 0)),
                     .number(Double(matrix.count))]
                }
                tables.append(.init(section: nil, title: "Матрицы", headers: ["Матрица", "Имя", "Строки", "Столбцы"], rows: rows))
            }
        }
        var report = AnalysisRun(title: "Сведения о рабочем листе", worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: selection.map(\.text), parameters: [], metrics: [])
        report.minitabTables = tables
        report.minitabSourceColumns = columns.map(\.id)
        report.minitabCommandLines = [command.text]
        return report
    }

    private static func eraseVariables(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws {
        let arguments = command.main.tokens.dropFirst()
        guard !arguments.isEmpty, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
            throw SigmaError.invalid("Укажите столбцы, константы или матрицы для ERASE.")
        }
        let variables = sheet.displayVariables
        let existing = Set(variables.map(\.id))
        var targets = Set<String>()
        for token in arguments {
            try cancellation()
            let text = token.value.uppercased()
            if !token.quoted, let range = text.wholeMatch(of: #/([CKM])([0-9]+)-([CKM])([0-9]+)/#) {
                guard range.1 == range.3, let start = Int(range.2), let end = Int(range.4), min(start, end) > 0 else {
                    throw SigmaError.invalid("Некорректный диапазон переменных \(token.value).")
                }
                if range.1 == "C" { try validateColumnNumber(max(start, end)) }
                if range.1 == "K" { _ = try SessionCalculator.constantID(.init(value: "K" + String(max(start, end)))) }
                let bounds = min(start, end)...max(start, end)
                let members = existing.filter { id in
                    id.first == range.1.first && Int(id.dropFirst()).map(bounds.contains) == true
                }
                targets.formUnion(members)
            } else if !token.quoted, existing.contains(text) {
                targets.insert(text)
            } else {
                let matches = variables.filter { $0.name.caseInsensitiveCompare(token.value) == .orderedSame }
                guard matches.count == 1 else {
                    throw SigmaError.invalid("Переменная \(token.text) отсутствует или имя неоднозначно. Укажите номер переменной.")
                }
                targets.insert(matches[0].id)
            }
        }
        guard !targets.isEmpty else { return }
        if let dependent = sheet.formulas?.first(where: { !targets.contains($0.key) && !targets.isDisjoint(with: $0.value.dependencies) }) {
            throw SigmaError.invalid("Переменная используется формулой \(dependent.key). Снимите формулу перед удалением.")
        }
        sheet.removeFormulas(for: Array(targets))
        for id in targets.sorted() {
            try cancellation()
            if id.first == "C" { try sheet.deleteColumn(id: id) }
            else if let index = Int(id.dropFirst()) {
                if id.first == "K" {
                    sheet.constants?.removeValue(forKey: index)
                    sheet.minitabIdentity?.constantUUIDs?.removeValue(forKey: index)
                } else {
                    sheet.matrices?.removeValue(forKey: index)
                    sheet.matrixIdentities?.removeValue(forKey: index)
                }
            }
        }
        if sheet.constants?.isEmpty == true { sheet.constants = nil }
        if sheet.matrices?.isEmpty == true { sheet.matrices = nil }
        if sheet.matrixIdentities?.isEmpty == true { sheet.matrixIdentities = nil }
        sheet.dataRevision = UUID()
    }

    private static func roundDates(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> Column {
        guard command.main.tokens.count == 3 else { throw SigmaError.invalid("Укажите исходный столбец даты и столбец назначения.") }
        let source = try column(command.main.tokens[1], in: sheet)
        guard source.kind == .dateSerial, source.dateDisplay != .elapsedMinutes, source.dateDisplay != .elapsedHours else {
            throw SigmaError.invalid("Для DROUND нужен столбец даты или времени.")
        }
        var unit: DateRounding.Unit?
        var method: DateRounding.Method = .down
        for line in command.subcommands where !line.tokens.isEmpty {
            guard line.tokens.count == 1 else { throw SigmaError.invalid("Подкоманды DROUND не принимают аргументов.") }
            if let selected = DateRounding.Unit.allCases.first(where: { $0.rawValue == line.verb || $0.rawValue.prefix(4) == line.verb }), unit == nil {
                unit = selected
            } else if ["UP", "NEAR", "NEAREST"].contains(line.verb), method == .down {
                method = line.verb == "UP" ? .up : .nearest
            } else { throw SigmaError.invalid("Выберите одну единицу и один метод округления DROUND.") }
        }
        guard let unit else { throw SigmaError.invalid("Выберите единицу округления DROUND.") }
        let id = try destination(command.main.tokens[2], in: &sheet, allowBareName: true)
        let values: [Cell] = try source.values.prefix(source.dataRowCount).enumerated().map { index, value in
            if index.isMultiple(of: 1024) { try cancellation() }
            guard let number = value.number else { return .missing }
            let rounded = try DateRounding.round(number, unit: unit, method: method)
            return .number(source.dateDisplay == .time ? WorksheetDates.timePart(rounded) : rounded)
        }
        return Column(id: id, name: id, kind: .dateSerial, values: values, dateDisplay: source.dateDisplay)
    }

    private static func convertWorksheetColumns(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> String? {
        let numeric = command.main.verb != "TEXT"
        let args = try expandColumns(Array(command.main.tokens.dropFirst()))
        guard !args.isEmpty, args.count.isMultiple(of: 2) else {
            throw SigmaError.invalid("Укажите исходные столбцы и столько же столбцов назначения.")
        }
        let sources = try args.prefix(args.count / 2).map { try column($0, in: sheet) }
        if numeric, args.count != 2 || sources.first?.kind == .numeric {
            throw SigmaError.invalid("Для NUMERIC укажите один столбец текста или даты и один столбец назначения.")
        }
        var format: FloatingPointFormatStyle<Double> = .number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.significantDigits(1...15))
        var precisionSpecified = false
        var components: [TextDateComponent] = []
        var shortYear: Bool?
        var missing: String?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            if let component = TextDateComponent.allCases.first(where: { $0.rawValue == clause.verb || $0.rawValue.prefix(4) == clause.verb }) {
                guard clause.tokens.count == 1, !components.contains(component), sources.allSatisfy({ $0.kind == .dateSerial && $0.dateDisplay != .elapsedHours && $0.dateDisplay != .elapsedMinutes }) else {
                    throw SigmaError.invalid("Для извлечения компонентов нужны столбцы даты и времени и разные компоненты.")
                }
                components.append(component)
                continue
            }
            if ["TWODIGIT", "TWOD", "FOURDIGIT", "FOUR"].contains(clause.verb) {
                guard clause.tokens.count == 1, shortYear == nil else { throw SigmaError.invalid("Выберите один формат года.") }
                shortYear = clause.verb.hasPrefix("TWO")
                continue
            }
            guard !numeric else { throw SigmaError.invalid("Недопустимая подкоманда NUMERIC: " + clause.verb) }
            guard clause.tokens.count == 2 else { throw SigmaError.invalid("Укажите один параметр для " + clause.verb + ".") }
            let argument = clause.tokens[1]
            switch clause.verb {
            case "MISSING", "MISS":
                guard missing == nil, argument.quoted else { throw SigmaError.invalid("Укажите текст для пропущенных значений.") }
                missing = argument.value
            case "DECIMALS", "DECI", "SIGNIFICANT", "SIGN":
                let decimals = clause.verb.hasPrefix("DECI")
                guard !precisionSpecified, sources.allSatisfy({ $0.kind == .numeric }),
                      let value = try scalarArgument(argument, sheet: sheet), let digits = Int(exactly: value),
                      (decimals ? 0...15 : 1...6).contains(digits) else {
                    throw SigmaError.invalid("Для числовых столбцов задайте DECIMALS (0–15) или SIGNIFICANT (1–6).")
                }
                precisionSpecified = true
                format = format.precision(decimals ? .fractionLength(digits) : .significantDigits(digits))
            default: throw SigmaError.invalid("Подкоманда TEXT " + clause.verb + " пока недоступна.")
            }
        }
        guard shortYear == nil || components.contains(.year) else { throw SigmaError.invalid("Укажите YEAR для выбора формата года.") }
        let targets = try args.suffix(sources.count).map { try destination($0, in: &sheet, allowBareName: true) }
        guard Set(targets).count == targets.count else { throw SigmaError.invalid("Укажите разные столбцы назначения.") }
        for (source, target) in zip(sources, targets) {
            let input = SessionCalculator.Value(cells: Array(source.values.prefix(source.dataRowCount)), kind: source.kind, isScalar: false)
            let converted = try SessionCalculator.Value.rows([input], kind: numeric ? .numeric : .text, cancellation: cancellation) { row in
                switch row[0] {
                case .missing: return numeric ? .missing : SessionCalculator.Value.text(missing ?? "")
                case .text(let text):
                    guard numeric else { return .text(text) }
                    if DelimitedWorkbook.isMissingNumber(text) { return .missing }
                    guard let value = DelimitedWorkbook.number(text) ?? DelimitedWorkbook.percentage(text) else {
                        throw SigmaError.invalid("Значение «\(text)» в столбце \(source.id) нельзя преобразовать в число.")
                    }
                    return .number(value)
                case .number(let number):
                    if source.kind == .dateSerial {
                        if !components.isEmpty {
                            let value = try TextDateComponent.extract(components, serial: number, shortYear: shortYear ?? false, numeric: numeric)
                            return numeric ? SessionCalculator.Value.number(Double(value)) : .text(value)
                        }
                        if numeric { return .number(number) }
                        guard let text = WorksheetDates.format(number, as: source.dateDisplay ?? .dateTime) else {
                            throw SigmaError.invalid("Дата выходит за диапазон текстового представления.")
                        }
                        return .text(text)
                    }
                    return .text(number.formatted(format))
                }
            }
            try sheet.storeValue(converted, at: target)
        }
        return targets.last
    }

    private static func concatenateColumns(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> Column {
        let args = try expandColumns(Array(command.main.tokens.dropFirst()))
        guard args.count >= 3, let target = args.last, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
            throw SigmaError.invalid("Укажите текстовые столбцы и столбец назначения для CONCATENATE.")
        }
        let inputs = try args.dropLast().map { token in
            let source = try column(token, in: sheet)
            guard source.kind == .text else { throw SigmaError.invalid("Для CONCATENATE нужны текстовые столбцы.") }
            return SessionCalculator.Value(cells: Array(source.values.prefix(source.dataRowCount)), kind: .text, isScalar: false)
        }
        let value = try SessionTextFunctions.concatenate(inputs, cancellation: cancellation)
        let id = try destination(target, in: &sheet, allowBareName: true)
        return Column(id: id, name: id, kind: .text, values: value.cells, storedRowCount: value.cells.count)
    }

    private static func indicatorColumns(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> [Column] {
        guard command.main.tokens.count >= 3, command.subcommands.allSatisfy({ $0.tokens.isEmpty }) else {
            throw SigmaError.invalid("Укажите исходный столбец и столбцы для индикаторов.")
        }
        let source = try column(command.main.tokens[1], in: sheet)
        let levels = try source.indicatorLevels()
        let targets = try expandColumns(Array(command.main.tokens.dropFirst(2)))
        guard targets.count == levels.count else { throw SigmaError.invalid("Число столбцов назначения должно совпадать с числом категорий.") }
        let ids = try targets.map { try destination($0, in: &sheet, allowBareName: true) }
        guard Set(ids).count == ids.count else { throw SigmaError.invalid("Для каждого индикатора укажите отдельный столбец.") }
        let count = source.dataRowCount
        guard sheet.rowCount <= WorkbookReading.maxCells / sheet.columns.count else { throw SigmaError.invalid("Превышен допустимый размер листа.") }
        return try zip(ids, levels).map { id, level in
            try cancellation()
            let cells: [Cell] = source.values.prefix(count).map { value in
                value == .missing || value == .text("") ? .missing : .number(value == level ? 1 : 0)
            }
            return Column(id: id, name: id, kind: .numeric, values: cells, storedRowCount: count)
        }
    }

    private static func centeredColumns(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> [Column] {
        let invalid = SigmaError.invalid("Укажите исходные столбцы и столько же столбцов назначения для CENTER.")
        let args = try expandColumns(Array(command.main.tokens.dropFirst()))
        let separator = Token(value: ",")
        let inputs: ArraySlice<Token>, targets: ArraySlice<Token>
        if let comma = args.firstIndex(of: separator) {
            inputs = args[..<comma]
            targets = args[(comma + 1)...]
        } else {
            inputs = args.prefix(args.count / 2)
            targets = args.dropFirst(inputs.count)
        }
        guard !inputs.isEmpty, inputs.count == targets.count, !targets.contains(separator) else { throw invalid }
        let sources = try inputs.map { try column($0, in: sheet) }
        guard sources.allSatisfy({ $0.kind == .numeric }) else { throw SigmaError.invalid("Для CENTER нужны числовые столбцы.") }
        var options = [String: [Double]]()
        for line in command.subcommands where !line.tokens.isEmpty {
            let key = line.verb
            let values = try line.tokens.dropFirst().map { token in
                guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else {
                    throw SigmaError.invalid("Для \(key) нужны числовые константы.")
                }
                return value
            }
            guard ["MINMAX", "LOCATION", "SCALE"].contains(key), options[key] == nil else {
                throw SigmaError.invalid("Проверьте подкоманду \(key) команды CENTER.")
            }
            if key == "MINMAX" {
                guard values.isEmpty || (values.count == 2 && values[0] < values[1]) else {
                    throw SigmaError.invalid("Нижняя граница MINMAX должна быть меньше верхней.")
                }
            } else {
                guard values.isEmpty || values.count == 1 || values.count == sources.count,
                      key != "SCALE" || values.allSatisfy({ $0 > 0 }) else {
                    throw SigmaError.invalid("Проверьте число параметров \(key) и положительность масштаба.")
                }
            }
            options[key] = values
        }
        if options.isEmpty { options = ["LOCATION": [], "SCALE": []] }
        guard options["MINMAX"] == nil || options.count == 1 else {
            throw SigmaError.invalid("Используйте MINMAX отдельно от LOCATION и SCALE.")
        }
        let ids = try targets.map { try destination($0, in: &sheet, allowBareName: true) }
        return try sources.enumerated().map { index, source in
            try cancellation()
            let values = source.values.compactMap(\.number)
            func parameter(_ list: [Double]) -> Double? { list.count > 1 ? list[index] : list.first }
            let shift: Double, divisor: Double
            var lower = 0.0, upper = 1.0
            if let bounds = options["MINMAX"] {
                guard let min = values.min(), let max = values.max() else { throw invalid }
                shift = min
                divisor = max - min
                lower = bounds.first ?? -1
                upper = bounds.last ?? 1
            } else {
                let location = options["LOCATION"], scale = options["SCALE"]
                let mean = try location?.isEmpty == true || scale?.isEmpty == true ? Statistics.center(values) : 0
                shift = location.map { parameter($0) ?? mean } ?? 0
                divisor = try scale.map { try parameter($0) ?? sqrt(Statistics.sampleVariance(values, center: mean)) } ?? 1
            }
            guard divisor.isFinite, divisor > 0 else { throw SigmaError.invalid("Нулевой или недопустимый масштаб в столбце «\(source.name)».") }
            let cells = try source.values.map { cell -> Cell in
                guard let x = cell.number else { return .missing }
                let scaled = (x - shift) / divisor
                let y = options["MINMAX"] == nil ? scaled : lower * (1 - scaled) + upper * scaled
                guard y.isFinite else { throw SigmaError.invalid("Результат CENTER вне числового диапазона.") }
                return .number(y)
            }
            return Column(id: ids[index], name: ids[index], kind: .numeric, values: cells, storedRowCount: source.dataRowCount)
        }
    }

    private static func meshColumns(_ command: Command, sheet: inout Worksheet, cancellation: () throws -> Void) throws -> [Column] {
        let invalid = SigmaError.invalid("Проверьте границы сетки, число точек и столбцы назначения MESH.")
        var destinations = Array(command.main.tokens.dropFirst())
        guard destinations.count == 2 else { throw invalid }
        var x = (low: -5.0, high: 5.0, count: 11), y = x
        var function: MeshFunction?
        var parameters: [Double]?
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = clause.tokens.dropFirst()
            guard seen.insert(clause.verb).inserted else { throw invalid }
            if let selected = MeshFunction(rawValue: clause.verb) {
                guard function == nil, args.count == 1, let target = args.first else { throw invalid }
                function = selected
                destinations.append(target)
                continue
            }
            guard clause.verb == "PARAMS" || (["XMESH", "YMESH"].contains(clause.verb) && args.count == 3) else { throw invalid }
            let values = try args.map { token in
                guard let value = try scalarArgument(token, sheet: sheet), value.isFinite else { throw invalid }
                return value
            }
            if clause.verb == "PARAMS" {
                parameters = values
            } else {
                guard values[0] < values[1], let n = Int(exactly: values[2]), n >= 2 else { throw invalid }
                if clause.verb == "XMESH" { x = (values[0], values[1], n) } else { y = (values[0], values[1], n) }
            }
        }
        let coefficients = parameters ?? function?.defaults ?? []
        guard function?.accepts(coefficients) ?? (parameters == nil) else { throw invalid }
        let ids = try destinations.map { try destination($0, in: &sheet, allowBareName: true) }
        guard Set(ids).count == ids.count, y.count <= WorkbookReading.maxCells / sheet.columns.count / x.count else { throw invalid }
        func axis(_ low: Double, _ high: Double, _ count: Int) -> [Double] {
            (0..<count).map { index in
                let fraction = Double(index) / Double(count - 1)
                return low * (1 - fraction) + high * fraction
            }
        }
        let xs = axis(x.low, x.high, x.count)
        var columns = ids.map { Column(id: $0, name: $0, kind: .numeric, values: [], storedRowCount: x.count * y.count) }
        for v in axis(y.low, y.high, y.count) {
            try cancellation()
            for u in xs {
                columns[0].values.append(.number(u))
                columns[1].values.append(.number(v))
                if let function {
                    let z = function.value(x: u, y: v, parameters: coefficients)
                    guard z.isFinite else { throw invalid }
                    columns[2].values.append(.number(z))
                }
            }
        }
        return columns
    }

    private static func datePattern(_ command: Command, id: String, sheet: Worksheet,
                                 cancellation: () throws -> Void) throws -> Column {
        var each = 1, cycles = 1
        var values: [Cell] = []
        var hasDate = false, hasTime = false
        var start: Double?, end: Double?
        var increment: (DatePatternUnit, Int)?
        var seen = Set<String>()
        for clause in command.subcommands where !clause.tokens.isEmpty {
            guard seen.insert(clause.verb).inserted else { throw SigmaError.invalid("Повторная подкоманда DSET.") }
            let args = clause.tokens.dropFirst()
            if let unit = DatePatternUnit(rawValue: clause.verb) {
                guard increment == nil, args.count == 1, let token = args.first,
                      let step = try scalarArgument(token, sheet: sheet).flatMap(Int.init(exactly:)), step > 0 else {
                    throw SigmaError.invalid("Выберите одну единицу шага и положительное целое значение.")
                }
                increment = (unit, step)
                continue
            }
            switch clause.verb {
            case "LIST", "DSTART", "DEND":
                guard clause.verb == "LIST" || args.count == 1 else { throw SigmaError.invalid("Укажите одну границу ряда DSET.") }
                func store(_ value: Double) {
                    switch clause.verb {
                    case "DSTART": start = value
                    case "DEND": end = value
                    default: values.append(.number(value))
                    }
                }
                for token in args {
                    try cancellation()
                    guard values.count < WorkbookReading.maxCells else { throw SigmaError.invalid("Слишком длинный список DSET.") }
                    let text: String
                    if token.quoted { text = token.value }
                    else if let k = try SessionCalculator.constantID(token), let constant = sheet.resolvedConstant(k) {
                        if let number = constant.value, WorksheetDates.contains(number) {
                            store(number)
                            hasDate = true
                            hasTime = hasTime || WorksheetDates.timePart(number) != 0
                            continue
                        }
                        guard let stored = constant.text else { throw SigmaError.invalid("Укажите константу с датой или временем.") }
                        text = stored
                    } else { throw SigmaError.invalid("Заключите дату или время в кавычки либо укажите константу.") }
                    guard let value = WorksheetDates.parse(text) else { throw SigmaError.invalid("Проверьте дату или время «\(text)».") }
                    let clockOnly = text.trimmingCharacters(in: .whitespaces).prefixMatch(of: #/[0-9]{1,2}:/#) != nil
                    hasDate = hasDate || !clockOnly
                    hasTime = hasTime || text.contains(":")
                    store(value)
                }
            case "RLIST", "RVALUE":
                guard args.count == 1, let token = args.first,
                      let count = try scalarArgument(token, sheet: sheet).flatMap(Int.init(exactly:)),
                      (1...WorkbookReading.maxCells).contains(count) else { throw SigmaError.invalid("Укажите положительное целое число повторов.") }
                if clause.verb == "RLIST" { cycles = count } else { each = count }
            default: throw SigmaError.invalid("Неподдерживаемая подкоманда DSET: \(clause.verb).")
            }
        }
        if !seen.contains("LIST") {
            guard let start, let end, let (unit, step) = increment else {
                throw SigmaError.invalid("Укажите DSTART, DEND и единицу шага DSET.")
            }
            values = try unit.series(from: start, through: end, step: step,
                                     limit: WorkbookReading.maxCells / cycles / each, cancellation: cancellation)
            if hasDate, values.contains(where: { $0.number.map(WorksheetDates.timePart) != 0 }) { hasTime = true }
        } else if start != nil || end != nil || increment != nil {
            throw SigmaError.invalid("Выберите список LIST или границы ряда DSET.")
        }
        guard !values.isEmpty, values.count <= WorkbookReading.maxCells / cycles / each else {
            throw SigmaError.invalid("Проверьте число дат и повторов в списке DSET.")
        }
        var output: [Cell] = []
        output.reserveCapacity(values.count * each * cycles)
        for _ in 0..<cycles {
            for value in values {
                try cancellation()
                output.append(contentsOf: repeatElement(value, count: each))
            }
        }
        return Column(id: id, name: id, kind: .dateSerial, values: output, storedRowCount: output.count,
                      dateDisplay: hasDate ? (hasTime ? .dateTime : .date) : .time)
    }

    private static func scalarArgument(_ token: Token, sheet: Worksheet) throws -> Double? {
        if let id = try SessionCalculator.constantID(token) {
            guard let number = sheet.resolvedConstant(id)?.value else {
                throw SigmaError.invalid("У константы K\(id) отсутствует числовое значение.")
            }
            return number
        }
        if let number = token.number, !number.isFinite { throw Statistics.rangeError }
        return token.number
    }

    private static func confidence(_ value: Double?) -> Double {
        let amount = value ?? 0.95
        return amount >= 1 ? amount / 100 : amount
    }

    private static func require(_ verb: Verb, _ count: Int, allowed: [Int]) throws {
        guard allowed.contains(count) else {
            let lengths = allowed.map(String.init).joined(separator: " или ")
            throw SigmaError.invalid("Для \(verb.rawValue) укажите \(lengths) столбца.")
        }
    }

    private static func arithmetic(_ verb: Verb, tokens: [Token], sheet: inout Worksheet,
                                   cancellation: () throws -> Void) throws -> String? {
        enum Kind { case scalar, column, matrix }
        typealias Operand = (kind: Kind, columns: [[Double?]])
        func constant(_ token: Token) throws -> Int? {
            if !token.quoted { return try SessionCalculator.constantID(token) }
            let matches = sheet.constants?.filter { $0.value.name?.caseInsensitiveCompare(token.value) == .orderedSame }
            guard let first = matches?.first else { return nil }
            guard matches?.count == 1, try find(token, in: sheet) == nil else {
                throw SigmaError.invalid("Укажите номер переменной вместо неоднозначного имени.")
            }
            return first.key
        }
        func read(_ token: Token) throws -> Operand {
            if let id = try matrixNumber(token, in: sheet) {
                guard let matrix = sheet.matrices?[id] else { throw SigmaError.invalid("На листе нет матрицы M\(id).") }
                return (.matrix, matrix)
            }
            if let id = try constant(token) {
                guard let k = sheet.resolvedConstant(id), k.kind == .numeric else { throw SigmaError.invalid("Нужна числовая константа K\(id).") }
                return (.scalar, [[k.value]])
            }
            if let n = token.number, n.isFinite { return (.scalar, [[n]]) }
            let c = try column(token, in: sheet)
            guard c.kind == .numeric else { throw SigmaError.invalid("Нужен числовой столбец.") }
            return (.column, [c.values.prefix(c.dataRowCount).map(\.number)])
        }
        func packed(_ columns: [[Double?]]) -> MixedMatrix {
            var matrix = MixedMatrix(rows: columns[0].count, columns: columns.count)
            for (j, values) in columns.enumerated() {
                for (i, value) in values.enumerated() { matrix[i, j] = value ?? .nan }
            }
            return matrix
        }
        var result = try read(tokens[0])
        for token in tokens.dropFirst().dropLast() {
            try cancellation()
            let right = try read(token)
            let a = result.columns, b = right.columns
            let m = a[0].count, n = b[0].count
            let kind: Kind = result.kind == .matrix || right.kind == .matrix ? .matrix
                : result.kind == .column || right.kind == .column ? .column : .scalar
            if kind == .matrix, result.kind != .scalar, right.kind != .scalar, verb == .multiply {
                guard a.count == n, m > 0, m <= WorkbookReading.maxCells / b.count else {
                    throw SigmaError.invalid("Для умножения число столбцов слева должно совпадать с числом строк справа, а результат должен помещаться на листе.")
                }
                let product = packed(a).multiply(packed(b))
                result = (.matrix, (0..<product.columns).map { j in
                    (0..<product.rows).map { i in SessionCalculator.Value.finite(product[i, j]) }
                })
                continue
            }
            if kind == .matrix, result.kind != .scalar, right.kind != .scalar, m != n || a.count != b.count {
                throw SigmaError.invalid("Для этой операции размеры матриц должны совпадать.")
            }
            let rowCount = result.kind == .scalar ? n : right.kind == .scalar ? m : max(m, n)
            let width = max(a.count, b.count)
            let leftScalar = result.kind == .scalar, rightScalar = right.kind == .scalar
            var columns: [[Double?]] = []
            for j in 0..<width {
                let values = try (0..<rowCount).map { i -> Double? in
                    if i.isMultiple(of: 4096) { try cancellation() }
                    guard let x = leftScalar ? a[0][0] : (i < m ? a[j][i] : nil),
                          let y = rightScalar ? b[0][0] : (i < n ? b[j][i] : nil) else { return nil }
                    return SessionCalculator.Value.finite(verb == .add ? x + y : verb == .subtract ? x - y : x * y)
                }
                columns.append(values)
            }
            result = (kind, columns)
        }
        try cancellation()
        let target = tokens[tokens.count - 1]
        if let id = try matrixNumber(target, in: sheet) {
            guard !result.columns[0].isEmpty else { throw SigmaError.invalid("Нельзя сохранить пустую матрицу.") }
            sheet.setMatrix(result.columns, id: id)
            return nil
        }
        if let id = try constant(target) {
            guard result.columns.count == 1, result.columns[0].count == 1 else { throw SigmaError.invalid("Для константы нужен один элемент.") }
            try sheet.storeValue(.scalar(result.columns[0][0]), at: "K\(id)", row: nil)
            return nil
        }
        guard result.columns.count == 1 else { throw SigmaError.invalid("Для результата из нескольких столбцов укажите матрицу назначения.") }
        let values = result.columns[0].map { $0.map(Cell.number) ?? .missing }
        let output = Column(id: "", name: verb.rawValue, kind: .numeric, values: values, storedRowCount: values.count)
        return try store([output], in: &sheet, at: tokens.suffix(1)).last
    }

    private static func matrixNumber(_ token: Token, in sheet: Worksheet) throws -> Int? {
        if !token.quoted {
            let digits = token.value.dropFirst()
            guard token.value.first?.uppercased() == "M", !digits.isEmpty,
                  digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(digits), value > 0 else { return nil }
            return value
        }
        guard !token.value.isEmpty else { return nil }
        let matches = sheet.matrixIdentities?.filter { $0.value.name.caseInsensitiveCompare(token.value) == .orderedSame }
        guard let match = matches?.first else { return nil }
        guard matches?.count == 1, try find(token, in: sheet) == nil,
              sheet.constants?.values.contains(where: { $0.name?.caseInsensitiveCompare(token.value) == .orderedSame }) != true else {
            throw SigmaError.invalid("Имя «\(token.value)» неоднозначно. Укажите номер переменной.")
        }
        return match.key
    }

    private static func transpose(_ command: Command, source: Worksheet, workbook: inout Workbook,
                                  cancellation: () throws -> Void) throws -> String? {
        var inputs = try expandColumns(Array(command.main.tokens.dropFirst()))
        guard let first = inputs.first else { throw SigmaError.invalid("Для TRANSPOSE укажите столбцы или матрицу.") }
        var targets: [Token] = []
        if inputs.count > 1, let last = inputs.last, try matrixNumber(last, in: source) != nil || matrixNumber(first, in: source) != nil {
            targets = [inputs.removeLast()]
        }
        var append = false, newSheet: String?, names: Column?, labelTarget: Token?
        for clause in command.subcommands where !clause.tokens.isEmpty {
            let args = Array(clause.tokens.dropFirst())
            if ["VARNAMES", "VARN"].contains(clause.verb) {
                guard names == nil, args.count == 1 else { throw SigmaError.invalid("Для VARNAMES укажите один столбец.") }
                names = try column(args[0], in: source)
                continue
            }
            if ["LABELS", "LABE"].contains(clause.verb) {
                guard labelTarget == nil, args.count == 1 else { throw SigmaError.invalid("Для LABELS укажите один столбец.") }
                labelTarget = args[0]
                continue
            }
            guard targets.isEmpty, !append, newSheet == nil else { throw SigmaError.invalid("Выберите одно назначение для TRANSPOSE.") }
            switch clause.verb {
            case "STORE", "STOR":
                guard !args.isEmpty else { throw SigmaError.invalid("Для STORE укажите назначение.") }
                targets = try expandColumns(args)
            case "AFTER", "AFTE":
                guard args.isEmpty else { throw SigmaError.invalid("AFTER выполняется без аргументов.") }
                append = true
            case "NEWWS", "NEWW":
                if args.isEmpty { newSheet = "" }
                else if args.count == 1, args[0].quoted { newSheet = args[0].value }
                else if args.count == 1, let id = try SessionCalculator.constantID(args[0]), let text = source.constants?[id]?.text {
                    newSheet = text
                } else { throw SigmaError.invalid("Для NEWWS укажите имя листа в кавычках или текстовую константу.") }
            default: throw SigmaError.invalid("Проверьте подкоманду " + clause.verb + " для TRANSPOSE.")
            }
        }
        let columns: [Column]
        if let id = try matrixNumber(first, in: source) {
            guard inputs.count == 1 else { throw SigmaError.invalid("Укажите одну исходную матрицу.") }
            columns = try source.matrixColumns(id)
        } else {
            columns = try inputs.map { try column($0, in: source) }
        }
        let rows = columns.first?.dataRowCount ?? 0
        let matrixID = targets.count == 1 ? try matrixNumber(targets[0], in: source) : nil
        guard let template = columns.first, rows > 0, columns.allSatisfy({ $0.kind == template.kind && $0.dataRowCount == rows }),
              rows <= WorkbookReading.maxCells / columns.count,
              matrixID != nil || rows <= 2048 else {
            throw SigmaError.invalid("Для TRANSPOSE нужны непустые столбцы одного типа и одинаковой длины допустимого размера.")
        }
        if let names, names.dataRowCount != rows || names.values.prefix(rows).contains(.missing) {
            throw SigmaError.invalid("Для каждой строки требуется имя выходного столбца.")
        }
        let output = try (0..<rows).map { row in
            if row.isMultiple(of: 1024) { try cancellation() }
            let id = "C" + String(row + 2)
            return Column(id: id, name: names.map { $0.displayText(for: $0.values[row]) } ?? "Row " + String(row + 1), kind: template.kind,
                          values: columns.map { row < $0.values.count ? $0.values[row] : .missing },
                          storedRowCount: columns.count, dateDisplay: template.dateDisplay)
        }
        let labels = Column(id: "C1", name: "Labels", kind: .text, values: columns.map { .text($0.name) })
        if labelTarget != nil && (append || newSheet != nil || targets.isEmpty) {
            throw SigmaError.invalid("Для LABELS укажите столбцы или матрицу назначения через STORE.")
        }
        var sheet = source
        var last: String?
        if let matrixID {
            try sheet.storeMatrix(output, id: matrixID)
            if let labelTarget {
                let id = try destination(labelTarget, in: &sheet)
                try sheet.storeAnalysisColumns([labels], replacing: [id])
                last = id
            }
        } else if !targets.isEmpty {
            guard targets.count == rows else { throw SigmaError.invalid("Число выходных столбцов должно совпадать с числом исходных строк.") }
            let ids = try targets.map { try destination($0, in: &sheet) }
            if let labelTarget {
                let id = try destination(labelTarget, in: &sheet)
                guard !ids.contains(id) else { throw SigmaError.invalid("Для LABELS нужен отдельный столбец.") }
                try sheet.storeAnalysisColumns([labels], replacing: [id])
            }
            try sheet.storeAnalysisColumns(output, replacing: ids)
            if names != nil {
                for (id, column) in zip(ids, output) { try sheet.renameColumn(id: id, name: column.name) }
            }
            last = ids.last
        } else if append {
            try sheet.storeAnalysisColumns([labels] + output)
            last = sheet.columns.last?.id
        } else {
            var name = newSheet ?? ""
            if name.isEmpty {
                let existing = Set(workbook.sheets.map(\.name))
                var index = workbook.sheets.count + 1
                repeat { name = "Лист " + String(index); index += 1 } while existing.contains(name)
            }
            _ = try workbook.addSheet(name: name, columns: [labels] + output)
            return nil
        }
        try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true, cancellation: cancellation)
        return last
    }

    private static func copyMatrix(_ tokens: [Token], in sheet: inout Worksheet) throws -> String? {
        guard tokens.count >= 2, let last = tokens.last, let first = tokens.first else {
            throw SigmaError.invalid("Укажите источник и назначение COPY, например COPY C1-C3 M1.")
        }
        if let target = try matrixNumber(last, in: sheet) {
            let values: [Column]
            if tokens.count == 2, let source = try matrixNumber(first, in: sheet) {
                values = try sheet.matrixColumns(source)
            } else {
                values = try tokens.dropLast().map { try column($0, in: sheet) }
            }
            try sheet.storeMatrix(values, id: target)
            return nil
        }
        if let id = try matrixNumber(first, in: sheet) {
            return try store(sheet.matrixColumns(id), in: &sheet, at: tokens.dropFirst()).last
        }
        throw SigmaError.invalid("Укажите матрицу как источник или назначение COPY.")
    }

    private static func columnNumber(_ text: String) -> Int? {
        let upper = text.uppercased()
        let digits = upper.dropFirst()
        guard upper.first == "C", !digits.isEmpty,
              digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    private static func expandColumns(_ tokens: [Token]) throws -> [Token] {
        try tokens.flatMap { token in
            guard !token.quoted else { return [token] }
            let parts = token.value.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, let first = columnNumber(String(parts[0])),
                  let last = columnNumber(String(parts[1])) else { return [token] }
            guard (1...2_048).contains(first), (1...2_048).contains(last) else {
                throw SigmaError.invalid("Диапазон \(token.value) выходит за пределы C1–C2048.")
            }
            return stride(from: first, through: last, by: first <= last ? 1 : -1).map { Token(value: "C\($0)") }
        }
    }

    private static func find(_ token: Token, in sheet: Worksheet) throws -> Column? {
        if !token.quoted, let number = columnNumber(token.value) {
            try validateColumnNumber(number)
            return sheet.columns.first { $0.id == "C\(number)" }
        }
        let matches = sheet.columns.filter { $0.name.caseInsensitiveCompare(token.value) == .orderedSame }
        guard matches.count <= 1 else {
            throw SigmaError.invalid("На листе несколько столбцов «\(token.value)». Укажите номер C.")
        }
        return matches.first
    }

    static func column(_ token: SessionSyntax.Token, in sheet: Worksheet) throws -> Column {
        guard let column = try find(token, in: sheet) else {
            throw SigmaError.invalid("Столбец \(token.text) отсутствует на листе.")
        }
        return column
    }

    private static func validateColumnNumber(_ number: Int) throws {
        guard (1...2_048).contains(number) else {
            throw SigmaError.invalid("Номер столбца должен быть от C1 до C2048.")
        }
    }

    private static func store(_ output: [Column], in sheet: inout Worksheet, at tokens: ArraySlice<Token>) throws -> [String] {
        let ids = try tokens.map { try destination($0, in: &sheet) }
        try sheet.storeNumericColumns(output, replacing: ids)
        return ids
    }

    private static func destination(_ token: Token, in sheet: inout Worksheet, allowBareName: Bool = false) throws -> String {
        if let existing = try find(token, in: sheet) { return existing.id }
        if !token.quoted, let number = columnNumber(token.value) {
            try validateColumnNumber(number)
            let id = "C\(number)"
            try sheet.addColumn(id: id, name: id, kind: .numeric)
            return id
        }
        guard (token.quoted || allowBareName), !token.value.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw SigmaError.invalid("Укажите номер выходного столбца или его имя в кавычках.")
        }
        try sheet.addColumn(name: token.value, kind: .numeric)
        return sheet.columns[sheet.columns.count - 1].id
    }

    private static func validVariableName(_ name: String) -> Bool {
        name.utf16.count <= 31 && !name.hasPrefix("*") &&
            name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !name.contains("'") && !name.contains("#") && !name.contains("\0")
    }

    private static func storeCalculation(_ result: SessionCalculator.Assignment, in sheet: inout Worksheet) throws -> String? {
        if let id = try SessionCalculator.constantID(result.destination) {
            try sheet.storeValue(result.value, at: "K\(id)", row: result.row)
            return nil
        }
        let id = try destination(result.destination, in: &sheet, allowBareName: true)
        try sheet.storeValue(result.value, at: id, row: result.row)
        return id
    }

    private static func storeDiagnostics(_ diagnostics: NonparametricFits, in sheet: inout Worksheet,
                                         at destinations: ArraySlice<Token>) throws -> [String] {
        guard !destinations.isEmpty else { return [] }
        let columns = diagnostics.worksheetColumns()
        let output = Array([columns[2], columns[1]].prefix(destinations.count))
        return try store(output, in: &sheet, at: destinations)
    }
}
