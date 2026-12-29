import Foundation

public struct MinitabProjectTable: Codable, Equatable, Sendable {
    public let section: String?
    public let title: String?
    public let headers: [String]
    public let rows: [[Cell]]

    func validate() throws {
        guard !headers.isEmpty, headers.count <= 2_048, rows.count <= WorkbookReading.maxCells / headers.count,
              rows.allSatisfy({ $0.count == headers.count }) else {
            throw SigmaError.invalid("Сохранённая таблица Minitab повреждена.")
        }
    }
}

extension MinitabProjectTable {
    static func chiSquare(_ tests: [RegressionChiSquareTest], section: String) -> Self {
        Self(section: section, title: "Критерии", headers: ["Критерий", "DF", "χ²", "p"],
             rows: tests.map { [.text($0.name), .number(Double($0.df)), .number($0.statistic), .number($0.p)] })
    }
}

public struct MinitabProjectGraph: Codable, Equatable, Sendable {
    public struct ReportCard: Codable, Equatable, Sendable {
        public struct Row: Codable, Equatable, Sendable {
            public let check: String
            public let status: Int
            public let detail: String
        }
        public let headers: [String]
        public let rows: [Row]

        var isValid: Bool { headers.count == 3 && !rows.isEmpty && rows.count <= WorkbookReading.maxCells / 3 }
    }

    public struct DetectionScale: Codable, Equatable, Sendable {
        public let divisions: [Double]
        public let probabilities: [String]
        public let effects: [String]
        public let note: String
        public let explanation: String?

        enum CodingKeys: String, CodingKey {
            case divisions = "Divisions", probabilities = "DivisionTopLabels", effects = "DivisionBottomLabels"
            case note = "Note", explanation = "ToolTip"
        }

        var isValid: Bool {
            (2...32).contains(divisions.count) && probabilities.count == divisions.count && effects.count == divisions.count
                && divisions.allSatisfy { (0...1).contains($0) } && zip(divisions, divisions.dropFirst()).allSatisfy(<)
        }
    }

    public struct TimeSeries: Codable, Equatable, Sendable {
        public let subtitle: String?
        public let footnote: String?
        public struct Axes: Codable, Equatable, Sendable {
            public let xMin: Double
            public let xMax: Double
            public let yMin: Double
            public let yMax: Double
            public let positions: [Double]
            public let ticks: [Double]
            public let labels: [String]
            public internal(set) var yTicks: [Double]? = nil
            public internal(set) var xGrid: Bool? = nil
            public internal(set) var yGrid: Bool? = nil

            func valid(count: Int) -> Bool {
                xMin < xMax && (xMax - xMin).isFinite && yMin < yMax && (yMax - yMin).isFinite
                    && positions.count == count && positions.allSatisfy(\.isFinite)
                    && (1...2048).contains(ticks.count) && ticks.count == labels.count
                    && ticks.allSatisfy(\.isFinite) && zip(ticks, ticks.dropFirst()).allSatisfy(<)
                    && (yTicks.map { (1...2048).contains($0.count) && $0.allSatisfy(\.isFinite) && zip($0, $0.dropFirst()).allSatisfy(<) } ?? true)
            }
        }

        public internal(set) var axes: Axes?
        public let timeAxis: String
        public let valueAxis: String
        public let stamps: [String]
        public let values: [Double]
        public let connected: Bool
        public let symbols: Bool
        public internal(set) var sourceRows: [Int]? = nil
        public internal(set) var positions: [Double]? = nil
        public internal(set) var segments: [Int]? = nil

        var isValid: Bool {
            (connected || symbols) && !values.isEmpty && values.count <= WorkbookReading.maxCells
                && axes?.valid(count: values.count) != false && stamps.count == values.count && values.allSatisfy { $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber }
                && (positions.map { $0.count == values.count && $0.allSatisfy { $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber } && zip($0, $0.dropFirst()).allSatisfy(<) } ?? true)
                && (segments.map { $0.count == values.count && $0.first == 0 && $0.allSatisfy { (0..<values.count).contains($0) } && zip($0, $0.dropFirst()).allSatisfy { $1 == $0 || $1 == $0 + 1 } } ?? true)
                && (sourceRows.map { rows in
                    rows.count == values.count && rows.allSatisfy { (1...WorkbookReading.maxCells).contains($0) }
                        && zip(rows, rows.dropFirst()).allSatisfy(<)
                } ?? true)
        }
    }

    public struct XY: Codable, Equatable, Sendable {
        public struct AxisBounds: Codable, Equatable, Sendable {
            public let lower: Double
            public let upper: Double
            var isValid: Bool { lower.isFinite && upper.isFinite && lower < upper && (upper - lower).isFinite }
        }
        public struct Series: Codable, Equatable, Sendable {
            public let label: String
            public let points: [ResidualScatter.Point]
        }

        public struct ReferenceLabel: Codable, Equatable, Sendable {
            public let text: String
            public let color: String
            public init(text: String, color: String) { self.text = text; self.color = color }
        }

        public let xAxis: String
        public let yAxis: String
        public let series: [Series]
        public let connected: Bool
        public var referenceX: Double? = nil
        public var referenceY: Double? = nil
        public var equalityLine: Bool? = nil
        public var separatePanels: Bool? = nil
        public var xBounds: AxisBounds? = nil
        public var yBounds: AxisBounds? = nil
        public var xTicks: [Double]? = nil
        public var yTicks: [Double]? = nil
        public var xGrid: Bool? = nil
        public var yGrid: Bool? = nil
        public var xGridRGBA: String? = nil
        public var yGridRGBA: String? = nil
        public var xAxisRGBA: String? = nil
        public var yAxisRGBA: String? = nil
        public var subtitles: [String]? = nil
        public var footnotes: [String]? = nil
        public var xReferenceValues: [Double]? = nil
        public var yReferenceValues: [Double]? = nil
        public var xReferenceColors: [String]? = nil
        public var yReferenceColors: [String]? = nil
        public var xReferenceLabels: [ReferenceLabel?]? = nil
        public var yReferenceLabels: [ReferenceLabel?]? = nil
        public var marginalReferencesIncomplete: Bool? = nil
        public var xLowDisplay: MarginalPlot.AxisDisplay? = nil
        public var xHighDisplay: MarginalPlot.AxisDisplay? = nil
        public var yLowDisplay: MarginalPlot.AxisDisplay? = nil
        public var yHighDisplay: MarginalPlot.AxisDisplay? = nil
        public var markerRGBA: String? = nil
        public var markerType: Int? = nil
        public var markerSize: Double? = nil

        var isValid: Bool {
            func validTicks(_ values: [Double]?) -> Bool {
                values.map { (1...2048).contains($0.count) && $0.allSatisfy { $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber }
                    && zip($0, $0.dropFirst()).allSatisfy(<) } ?? true
            }
            guard !xAxis.isEmpty, !yAxis.isEmpty, (1...(connected && separatePanels == true ? 4 : 2)).contains(series.count),
                  Set(series.map(\.label)).count == series.count,
                  referenceX?.isFinite != false, referenceY?.isFinite != false,
                  xBounds?.isValid != false, yBounds?.isValid != false,
                  validTicks(xTicks), validTicks(yTicks), markerRGBA.map(Histogram.validColor) != false,
                  xGridRGBA.map(Histogram.validColor) != false, yGridRGBA.map(Histogram.validColor) != false,
                  xAxisRGBA.map(Histogram.validColor) != false, yAxisRGBA.map(Histogram.validColor) != false,
                  subtitles.map({ $0.count <= 2048 && $0.allSatisfy { !$0.isEmpty } }) != false,
                  footnotes.map({ $0.count <= 2048 && $0.allSatisfy { !$0.isEmpty } }) != false,
                  [xReferenceValues, yReferenceValues].allSatisfy({ values in
                      values.map { $0.count <= 2048 && $0.allSatisfy { $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber } } ?? true
                  }),
                  [(xReferenceValues, xReferenceColors), (yReferenceValues, yReferenceColors)].allSatisfy({ values, colors in
                      colors.map { $0.count == values?.count && $0.allSatisfy(Histogram.validColor) } ?? true
                  }),
                  [(xReferenceValues, xReferenceLabels), (yReferenceValues, yReferenceLabels)].allSatisfy({ values, labels in
                      labels.map { $0.count == values?.count && $0.allSatisfy { label in
                          label.map { !$0.text.isEmpty && Histogram.validColor($0.color) } ?? true
                      } } ?? true
                  }),
                  markerType.map({ (1...30).contains($0) }) != false,
                  markerSize.map({ $0.isFinite && (0.01...100).contains($0) }) != false else { return false }
            let missing = WorkbookReading.minitabMissingNumber
            var remaining = WorkbookReading.maxCells
            for sample in series {
                guard !sample.label.isEmpty, !sample.points.isEmpty, sample.points.count <= remaining,
                      sample.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) != missing && abs($0.y) != missing }),
                      !connected || zip(sample.points, sample.points.dropFirst()).allSatisfy({ a, b in
                          // ROC curves can rise vertically. Gain and lift can repeat the final point.
                          if a.x < b.x { return true }
                          guard a.x == b.x, separatePanels != true else { return false }
                          if equalityLine == true { return a.y <= b.y }
                          return referenceY == 1 && a.x == 100 && a.y == 1 && b.y == 1
                      }) else { return false }
                remaining -= sample.points.count
            }
            return true
        }
    }

    public struct PairedDependence: Codable, Equatable, Sendable {
        public struct Point: Codable, Equatable, Sendable {
            public let x: Cell
            public let level: Cell
            public let fit: Double
        }

        public let xAxis: String
        public let levelAxis: String
        public let responseAxis: String
        public let categoricalX: Bool
        public let centered: Bool
        public let points: [Point]

        var isValid: Bool {
            !xAxis.isEmpty && !levelAxis.isEmpty && !responseAxis.isEmpty
                && (1...WorkbookReading.maxCells / 3).contains(points.count)
                && points.allSatisfy {
                    $0.x != .missing && $0.level != .missing && $0.fit.isFinite
                        && $0.x.number?.isFinite != false && $0.level.number?.isFinite != false
                        && (categoricalX || $0.x.number != nil)
                }
        }
    }

    public let title: String
    public internal(set) var pairedDependence: PairedDependence? = nil
    public internal(set) var xy: XY? = nil
    public internal(set) var marginalHistogram: Bool? = nil
    public internal(set) var timeSeries: TimeSeries?
    public internal(set) var reportCard: ReportCard?
    public internal(set) var detectionScale: DetectionScale?
    public internal(set) var tables: [MinitabProjectTable]? = nil
    public internal(set) var bars: Bars? = nil
    public internal(set) var heatmap: Heatmap? = nil
    public internal(set) var histograms: [Histogram]? = nil
    public internal(set) var boxplots: [Boxplot]? = nil
    public internal(set) var individualValuePlots: [IndividualValuePlot]? = nil
    public internal(set) var probabilityPlots: [ProbabilityPlot]? = nil
    public internal(set) var residualScatters: [ResidualScatter]? = nil
    public internal(set) var effectPareto: EffectPareto? = nil
    public internal(set) var ecdfTables: [MinitabProjectTable]? = nil
    public internal(set) var distributionPlot: MinitabDistributionPlot? = nil

    var isValid: Bool {
        (marginalHistogram != true || (xy != nil && histograms?.count == 2))
            && pairedDependence?.isValid != false && xy?.isValid != false && timeSeries?.isValid != false && reportCard?.isValid != false && detectionScale?.isValid != false && tables?.allSatisfy { (try? $0.validate()) != nil } != false
            && bars?.isValid != false && heatmap?.isValid != false
            && histograms?.allSatisfy(\.isValid) != false && (histograms?.count ?? 0) <= 16
            && boxplots?.allSatisfy(\.isValid) != false && (boxplots?.count ?? 0) <= 16
            && individualValuePlots?.allSatisfy(\.isValid) != false && (individualValuePlots?.count ?? 0) <= 16
            && probabilityPlots?.allSatisfy(\.isValid) != false && (probabilityPlots?.count ?? 0) <= 16
            && residualScatters?.allSatisfy(\.isValid) != false && (1...2).contains(residualScatters?.count ?? 1)
            && effectPareto?.isValid != false
            && ecdfTables.map(EmpiricalCDF.safeForExport) != false
            && distributionPlot?.isValid != false
    }

    public struct ConfidenceInterval: Codable, Equatable, Sendable {
        public let lower: Double?
        public let upper: Double?
        public let level: Double

        var isValid: Bool {
            level > 0 && level < 1 && (lower != nil || upper != nil)
                && lower?.isFinite != false && upper?.isFinite != false
                && (lower ?? -.infinity) <= (upper ?? .infinity)
        }
    }

    public struct IndividualValuePlot: Codable, Equatable, Sendable {
        public typealias ConfidenceInterval = MinitabProjectGraph.ConfidenceInterval
        typealias SourceRows = [[[Int]?]]

        public struct Group: Codable, Equatable, Sendable {
            public let label: String
            public let values: [Double]
            public var mean: Double? = nil
            public var confidenceInterval: ConfidenceInterval? = nil
            public var series: String? = nil
            public internal(set) var sourceRows: [Int]? = nil
        }

        public struct Panel: Codable, Equatable, Sendable {
            public let label: String
            public let groups: [Group]
        }

        public struct PanelLayout: Codable, Equatable, Sendable {
            public internal(set) var rows: Int? = nil
            public internal(set) var columns: Int? = nil
            public internal(set) var margin: Double? = nil
            public internal(set) var variablesFirst: Bool? = nil

            func isValid(for count: Int) -> Bool {
                if rows != nil || columns != nil {
                    guard let rows, let columns, (1...32).contains(rows), (1...32).contains(columns),
                          count <= rows * columns else { return false }
                }
                return margin.map { (0...0.25).contains($0) } != false
            }
        }

        public let categoryAxis: String
        public let valueAxis: String
        public let panels: [Panel]
        public var showsMeanSymbols: Bool? = nil
        public var connectsMeans: Bool? = nil
        public struct Jitter: Codable, Equatable, Sendable {
            public let x: Double
            public let y: Double
            var isValid: Bool { (0...1).contains(x) && (0...1).contains(y) }
        }

        public var jitter: Jitter? = nil
        public var showsIndividualSymbols: Bool? = nil
        public var reference: Double? = nil
        public var errorBarMultiplier: Double? = nil
        public var valueDateDisplay: Column.DateDisplay? = nil
        public internal(set) var valueRange: ClosedRange<Double>? = nil
        public internal(set) var panelLayout: PanelLayout? = nil

        var isValid: Bool {
            guard jitter?.isValid != false, (1...32).contains(panels.count), reference?.isFinite != false,
                  errorBarMultiplier.map({ $0.isFinite && $0 > 0 }) != false,
                  valueRange.map({ ($0.upperBound - $0.lowerBound).isFinite }) != false,
                  panelLayout?.isValid(for: panels.count) != false else { return false }
            var total = 0
            for panel in panels {
                guard (1...2_048).contains(panel.groups.count) else { return false }
                var minimum = Double.infinity
                var maximum = -Double.infinity
                for group in panel.groups {
                    guard group.values.count <= WorkbookReading.maxCells - total,
                          group.values.allSatisfy(\.isFinite), group.mean?.isFinite != false,
                          group.confidenceInterval?.isValid != false,
                          group.sourceRows.map({ rows in
                              rows.count == group.values.count && rows.allSatisfy { (1...WorkbookReading.maxCells).contains($0) }
                          }) != false else { return false }
                    total += group.values.count
                    let bounds = [group.confidenceInterval?.lower, group.confidenceInterval?.upper].compactMap { $0 }
                    minimum = min(minimum, group.values.min() ?? .infinity, bounds.min() ?? .infinity)
                    maximum = max(maximum, group.values.max() ?? -.infinity, bounds.max() ?? -.infinity)
                }
                guard (maximum - minimum).isFinite else { return false }
            }
            return total > 0
        }
    }

    public struct Boxplot: Codable, Equatable, Sendable {
        public struct Group: Codable, Equatable, Sendable {
            public let label: String
            public let count: Int
            public let summary: BoxPlotSummary?
            public var mean: Double? = nil
            public var confidenceInterval: ConfidenceInterval? = nil
            var observations: [Double]? = nil

            var isValid: Bool {
                (0...WorkbookReading.maxCells).contains(count) && (summary == nil) == (count == 0)
                    && summary?.isValid != false && (summary?.outliers.count ?? 0) <= count && mean?.isFinite != false
                    && confidenceInterval?.isValid != false
                    && observations.map { $0.count == count && $0.allSatisfy(\.isFinite) } != false
            }
        }

        public struct Panel: Codable, Equatable, Sendable {
            public let label: String
            public let groups: [Group]

            public var dataRange: ClosedRange<Double>? {
                let edges = groups.flatMap { group -> [Double] in
                    [group.summary?.low, group.summary?.high, group.summary?.lowerQuartile, group.summary?.upperQuartile,
                     group.summary?.outliers.min(), group.summary?.outliers.max(),
                     group.confidenceInterval?.lower, group.confidenceInterval?.upper].compactMap { $0 }
                }
                guard let minimum = edges.min(), let maximum = edges.max(), (maximum - minimum).isFinite else { return nil }
                return minimum...maximum
            }

            var isValid: Bool {
                (1...2_048).contains(groups.count) && groups.allSatisfy(\.isValid)
                    && groups.contains { $0.count > 0 } && dataRange != nil
            }
        }

        public let categoryAxis: String
        public let valueAxis: String
        public let panels: [Panel]
        public var showsMeanSymbols: Bool? = nil
        public var connectsMeans: Bool? = nil
        public internal(set) var valueRange: ClosedRange<Double>? = nil
        public internal(set) var valueDateDisplay: Column.DateDisplay? = nil

        public internal(set) var panelLayout: IndividualValuePlot.PanelLayout? = nil

        var isValid: Bool {
            panelLayout?.isValid(for: panels.count) != false && (1...32).contains(panels.count) && panels.allSatisfy(\.isValid)
                && valueRange.map { ($0.upperBound - $0.lowerBound).isFinite } != false
        }
    }

    public struct Bars: Codable, Equatable, Sendable {
        public let categories: [String]
        public let labels: [String]
        public let values: [[Double?]]
        public let categoryAxis: String
        public let valueAxis: String
        public let stacked: Bool
        public var seriesAxis: String? = nil
        public var horizontal: Bool? = nil

        var isValid: Bool {
            !categories.isEmpty && !labels.isEmpty && labels.count == values.count
                && labels.count <= 2_048 / categories.count
                && Set(labels).count == labels.count && Set(categories).count == categories.count
                && values.allSatisfy { $0.count == categories.count && $0.allSatisfy { $0?.isFinite != false } }
                && bounds != nil
        }

        var bounds: ClosedRange<Double>? {
            var low = 0.0, high = 0.0
            for index in categories.indices {
                let column = values.compactMap { $0[index] }
                if stacked {
                    low = min(low, column.reduce(0) { $0 + min(0, $1) })
                    high = max(high, column.reduce(0) { $0 + max(0, $1) })
                } else {
                    low = min(low, column.min() ?? 0)
                    high = max(high, column.max() ?? 0)
                }
            }
            guard values.contains(where: { $0.contains(where: { $0 != nil }) }),
                  (high - low).isFinite else { return nil }
            return low...high
        }
    }

    public struct Heatmap: Codable, Equatable, Sendable {
        public struct Tile: Codable, Equatable, Sendable {
            public let x: Int
            public let y: Int
            public let value: Double
        }

        public let columns: [String]
        public let rows: [String]
        public let tiles: [Tile]
        public let columnAxis: String
        public let rowAxis: String
        public let statistic: String
        public let low: Double
        public let high: Double
        public let center: Double?
        public let upperXAxis: Bool
        public var diverging: Bool? = nil

        var isValid: Bool {
            guard !columns.isEmpty, !rows.isEmpty, !tiles.isEmpty,
                  rows.count <= 2_048 / columns.count, tiles.count <= columns.count * rows.count,
                  Set(columns).count == columns.count, Set(rows).count == rows.count,
                  low.isFinite, high.isFinite, low <= high, (high - low).isFinite,
                  center.map({ low < $0 && $0 < high }) != false,
                  tiles.allSatisfy({ columns.indices.contains($0.x) && rows.indices.contains($0.y) && $0.value.isFinite })
            else { return false }
            return Set(tiles.map { $0.y * columns.count + $0.x }).count == tiles.count
        }
    }

    public struct Histogram: Codable, Equatable, Sendable {
        public struct Panel: Codable, Equatable, Sendable {
            public struct Point: Codable, Equatable, Sendable {
                public let x: Double
                public let y: Double
            }
            public let label: String
            public let bins: [HistogramBin]
            public let fit: [Point]

            var isValid: Bool {
                guard !bins.isEmpty, bins.count <= 2_048, fit.count <= 4_096,
                      bins.allSatisfy({ $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper && $0.count >= 0 }),
                      zip(bins, bins.dropFirst()).allSatisfy({ $0.upper == $1.lower }),
                      let low = bins.first?.lower, let high = bins.last?.upper, (high - low).isFinite else { return false }
                return fit.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.y >= 0 }
                    && zip(fit, fit.dropFirst()).allSatisfy { $0.x < $1.x }
            }
        }

        public let xAxis: String
        public let yAxis: String
        public let panels: [Panel]
        public let sharedY: Bool
        public internal(set) var fillRGBA: String? = nil

        static func validColor(_ value: String) -> Bool {
            value.utf8.count == 8 && value.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
        }
        var isValid: Bool { !panels.isEmpty && panels.count <= 32 && panels.allSatisfy(\.isValid) && (fillRGBA.map(Self.validColor) ?? true) }
    }
}

struct MinitabGraphCommand: Codable, Equatable, Sendable {
    static let currentPreviewVersion = 69
    let prefix: String
    let metadata: Data
    @ProjectCommandMembers var members: [String: Data]
    var previewVersion: Int? = nil
    var tableGroupPath: String? = nil
    var blobs: [String: Data]? = nil
    var packedTreeBytes: Int? = nil

    static func blobPath(_ link: String, count: Int) -> String? {
        guard let match = link.wholeMatch(of: #/\/?(blobs\/blob[0-9]+)\?size=([0-9]+)/#),
              Int(match.2) == count else { return nil }
        return String(match.1)
    }

    func validate() throws {
        if let path = tableGroupPath {
            guard path.hasPrefix(prefix + "/groups/"), path.hasSuffix("/group.json"),
                  members[path] != nil else { throw WorkbookReading.archiveError }
        }
        guard prefix.wholeMatch(of: #/commands\/[0-9]+/#) != nil,
              members.count + (blobs?.count ?? 0) <= WorkbookReading.maxArchiveEntries,
              packedTreeBytes.map({ (0...BoostingTreeArchive.Budget.maximumBytes).contains($0) }) != false,
              blobs?.allSatisfy({ path, bytes in
                  path.wholeMatch(of: #/blobs\/blob[0-9]+/#) != nil
                      && bytes.count.isMultiple(of: MemoryLayout<UInt64>.stride)
                      && bytes.count <= WorkbookReading.maxCells * MemoryLayout<UInt64>.stride
              }) != false,
              members[prefix + "/command.json"] != nil,
              members.keys.allSatisfy({ key in
                  key.hasPrefix(prefix + "/") && (try? WorkbookReading.archiveKey(key)) == key
              }) else { throw WorkbookReading.archiveError }
    }

    func restoringHistoricalMarginalReferences(_ original: MinitabProjectGraph) -> MinitabProjectGraph? {
        guard original.marginalHistogram == true, let xy = original.xy else { return nil }
        let graphFiles = members.keys.filter { key in
            key.hasPrefix(prefix + "/graphs/") && key.dropFirst(prefix.count).wholeMatch(of: #/\/graphs\/[0-9]+\/graph\.json/#) != nil
        }
        guard graphFiles.count == 1, let graphBytes = members[graphFiles[0]],
              let graph = try? JSONDecoder().decode(MinitabProjectOutput.GraphDocument.self, from: graphBytes),
              graph.figurePaths.count == 3 else { return nil }
        let paths = graph.figurePaths.compactMap { value -> String? in
            guard let path = try? WorkbookReading.archiveKey(value), path.hasPrefix(prefix + "/figures/"),
                  let link = path.dropFirst(prefix.count).wholeMatch(of: #/(\/figures\/[0-9]+\/figure)\/Figure(?:\/.*)?/#) else { return nil }
            return prefix + link.1 + ".json"
        }
        guard paths.count == 3, Set(paths).count == 3, paths.allSatisfy({ members[$0] != nil }) else { return nil }
        struct LinkedScatter: Decodable { let Figure: MinitabResidualPlotDocument.Scatter }
        let candidates = paths.compactMap { path -> MinitabProjectGraph.XY? in
            guard let data = members[path], let figure = try? JSONDecoder().decode(LinkedScatter.self, from: data) else { return nil }
            return figure.Figure.restoringMarginalReferences(in: xy)
        }
        guard candidates.count == 1 else { return nil }
        var restored = original
        restored.xy = candidates[0]
        return restored
    }

    private var singleGroupData: Data? {
        guard let groups = (try? JSONDecoder().decode(MinitabProjectOutput.Command.self, from: metadata))?.OutputGroups,
              groups.count == 1, let uri = groups[0].Uri,
              let key = try? WorkbookReading.archiveKey(uri + ".json"), key.hasPrefix(prefix + "/groups/") else { return nil }
        return members[key]
    }

    // Only the two linked alias tables were absent from older previews. Leave saved analysis output intact.
    func restoredAliasTables(treeBudget: BoostingTreeArchive.Budget) -> [MinitabProjectTable]? {
        guard let bytes = singleGroupData, bytes.range(of: Data("alias_header_table".utf8)) != nil else { return nil }
        return try? MinitabProjectOutput.decode(bytes, treeBudget: treeBudget).savedAliasTables
    }

    // Older NPLOT previews stored only titles or omitted the logarithm base or grouping subtitle.
    func restoredBinnedTables(for run: AnalysisRun, treeBudget: BoostingTreeArchive.Budget) -> [MinitabProjectTable]? {
        guard let bytes = singleGroupData,
              let output = try? MinitabProjectOutput.decode(bytes, treeBudget: treeBudget) else { return nil }
        var budget = WorkbookReading.maxCells
        let preview = output.results(budget: &budget) { _ in nil }
        let tables = preview.tables
        guard preview.complete, preview.graphs.isEmpty, BinnedScatterPlot.safeForExport(tables) else { return nil }
        let originalTitles = output.binnedTitlesWithoutSubtitles
        let panels = tables.count / 2
        if let old = run.minitabTables {
            guard run.minitabGraphs == nil, old.count == tables.count else { return nil }
            for i in tables.indices where old[i] != tables[i] {
                let table = tables[i]
                guard old[i].section == table.section, old[i].headers == table.headers,
                      old[i].title == table.title ||
                        (originalTitles.count == panels && old[i].title == originalTitles[i / 2]) else { return nil }
                if old[i].rows == table.rows { continue }
                guard i.isMultiple(of: 2) else { return nil }
                var rows = table.rows
                rows[0][4] = .missing
                rows[1][4] = .missing
                guard old[i].rows == rows else { return nil }
            }
        } else {
            let titles = stride(from: 0, to: tables.count, by: 2).map { MinitabProjectGraph(title: tables[$0].title ?? "") }
            guard run.minitabGraphs == titles ||
                (originalTitles.count == panels && run.minitabGraphs == originalTitles.map { MinitabProjectGraph(title: $0 ?? "") })
            else { return nil }
        }
        return tables
    }

    func rebuildPreview(source: Worksheet? = nil, treeBudget: BoostingTreeArchive.Budget,
                        columns: [String]? = nil, lines: [String]? = nil)
        -> (graphs: [MinitabProjectGraph], text: [String], actions: Set<MinitabProjectOutput.AssistantAction>,
            gage: GageRunChart.Result?) {
        var gage: GageRunChart.Result?
        let command = try? JSONDecoder().decode(MinitabProjectOutput.Command.self, from: metadata)
        var budget = 0
        var graphs: [MinitabProjectGraph] = []
        var text: [String] = []
        var actions = Set<MinitabProjectOutput.AssistantAction>()
        for group in command?.OutputGroups ?? [] {
            guard let uri = group.Uri, let key = try? WorkbookReading.archiveKey(uri + ".json"),
                  key.hasPrefix(prefix + "/groups/"), let bytes = members[key],
                  let output = try? MinitabProjectOutput.decode(bytes, treeBudget: treeBudget) else { continue }
            let preview = output.results(budget: &budget) { uri in
                MinitabProjectOutput.linkedGraph(uri, in: prefix, source: source, readBlob: { link, count in
                    guard let path = Self.blobPath(link, count: count), let data = blobs?[path] else { return nil }
                    return WorkbookReading.decodeNumericBlob(data, count: count)
                }) { key in
                    guard let data = members[key] else { return nil }
                    gage = output.nativeGage(data, key: key, command: command, source: source, columns: columns, lines: lines)
                    return data
                }
            }
            if !preview.complete || preview.graphs.count != 1 { gage = nil }
            actions.formUnion(output.assistantActions)
            graphs += preview.graphs
            text += preview.text
        }
        return (graphs, text, actions, gage)
    }
}

protocol TabularReport: Codable {
    func validate() throws
    var exportTables: [MinitabProjectTable] { get }
}

extension StoredGeneralizedModel: TabularReport {
    var exportTables: [MinitabProjectTable] {
        let rows: [[Cell]] = coefficients.map { coefficient in
            let interval = bounds(for: coefficient)
            return [.text(coefficient.term), .number(coefficient.estimate), .number(coefficient.standardError),
                    interval.lower.map(Cell.number) ?? .missing, interval.upper.map(Cell.number) ?? .missing]
        }
        return [MinitabProjectTable(section: nil, title: "Коэффициенты",
            headers: ["Член модели", "Оценка", "SE", "Нижняя ДГ", "Верхняя ДГ"], rows: rows)]
    }
}

extension OneSampleNonparametrics.Report: TabularReport {}
extension RankTests.Result: TabularReport {}
extension FriedmanTest.Result: TabularReport {}
extension BinaryFactorialAnalysis.Result: TabularReport {}

// Decoding many optional, typed reports must not keep their inline payloads in the worksheet parser's stack frame.
final class MinitabProjectOutput: Decodable {
    enum ExtraKey: String, CodingKey {
        case fittedLine = "CraftSigmaTab.FittedLine.v1"
        case attributeAgreement = "CraftSigmaTab.AttributeAgreement.v1"
        case gageLinearity = "CraftSigmaTab.GageLinearity.v1"
        case gageRR = "CraftSigmaTab.GageRR.v1"
        case typeOneGage = "CraftSigmaTab.TypeOneGage.v1"
        case emp = "CraftSigmaTab.EMP.v1"
        case adf = "CraftSigmaTab.AugmentedDickeyFuller.v1"
        case boxCoxTimeSeries = "CraftSigmaTab.TimeSeriesBoxCox.v1"
        case attributeCapability = "CraftSigmaTab.AttributeCapability.v1"
        case nonparametricCapability = "CraftSigmaTab.NonparametricCapability.v1"
        case nonnormalCapability = "CraftSigmaTab.NonnormalCapability.v1"
        case johnson = "CraftSigmaTab.JohnsonTransformation.v1"
        case distributionIdentification = "CraftSigmaTab.DistributionIdentification.v1"
        case automatedCapability = "CraftSigmaTab.AutomatedCapability.v1"
        case attributeGage = "CraftSigmaTab.AttributeGage.v1"
        case expandedGage = "CraftSigmaTab.ExpandedGage.v1"
        case toleranceIntervals = "CraftSigmaTab.ToleranceIntervals.v1"
        case acceptanceSampling = "CraftSigmaTab.AcceptanceSampling.v1"
        case variableAcceptanceSampling = "CraftSigmaTab.VariableAcceptanceSampling.v1"
        case acceptanceDecision = "CraftSigmaTab.AcceptanceDecision.v1"
        case gageRunChart = "CraftSigmaTab.GageRunChart.v1"
        case trendAnalysis = "CraftSigmaTab.TrendAnalysis.v1"
        case seasonalDecomposition = "CraftSigmaTab.SeasonalDecomposition.v1"
        case doubleExponential = "CraftSigmaTab.DoubleExponential.v1"
        case kMeans = "CraftSigmaTab.KMeans.v1"
        case correlations = "CraftSigmaTab.SeriesCorrelations.v1"
        case movingAverage = "CraftSigmaTab.MovingAverage.v1"
        case singleExponential = "CraftSigmaTab.SingleExponential.v1"
        case holtWinters = "CraftSigmaTab.HoltWinters.v1"
        case arima = "CraftSigmaTab.ARIMA.v1"
        case marsRegression = "CraftSigmaTab.MARSRegression.v1"
        case automaticRegression = "CraftSigmaTab.AutomaticRegression.v1"
        case automaticClassification = "CraftSigmaTab.AutomaticClassification.v1"
        case nativeMARSAlternative = "CraftSigmaTab.NativeMARSAlternative.v1"
        case graphSummary = "CraftSigmaTab.GraphSummary.v1"
        case stratifiedTimeSeries = "CraftSigmaTab.StratifiedTimeSeries.v1"
        case normalCapability = "CraftSigmaTab.NormalCapability.v1"
        case moodMedian = "CraftSigmaTab.MoodMedian.v1"
        case oneSample = "CraftSigmaTab.OneSampleNonparametrics.v1"
        case rankTest = "CraftSigmaTab.RankTest.v1"
        case generalizedModel = "CraftSigmaTab.GeneralizedModel.v1"
        case batchPrediction = "CraftSigmaTab.BatchPrediction.v1"
        case mixedPrediction = "CraftSigmaTab.MixedPrediction.v1"
        case friedman = "CraftSigmaTab.Friedman.v1"
        case factorialAnalysis = "CraftSigmaTab.FactorialAnalysis.v1"
        case surfaceGrid = "CraftSigmaTab.SurfaceGrid.v1"
        case surfaceAnalysis = "CraftSigmaTab.SurfaceAnalysis.v1"
        case binaryFactorial = "CraftSigmaTab.BinaryFactorial.v1"
        case binaryResponseSurface = "CraftSigmaTab.BinaryResponseSurface.v1"
        case binaryDefinitiveScreening = "CraftSigmaTab.BinaryDefinitiveScreening.v1"
        case oneWayANOVA = "CraftSigmaTab.OneWayANOVA.v1"
        case responseOptimization = "CraftSigmaTab.ResponseOptimization.v1"
        case predictiveOptimization = "CraftSigmaTab.PredictiveOptimization.v1"
        case predictiveModelDiagram = "CraftSigmaTab.PredictiveModelDiagram.v1"
        case mixedEffectsModel = "CraftSigmaTab.MixedEffectsModel.v1"
        case cartClassification = "CraftSigmaTab.CARTClassification.v1"
        case treeNetRegression = "CraftSigmaTab.TreeNetRegression.v1"
        case treeNetClassification = "CraftSigmaTab.TreeNetClassification.v1"
        case randomForestRegression = "CraftSigmaTab.RandomForestRegression.v1"
        case randomForestClassification = "CraftSigmaTab.RandomForestClassification.v1"
        case treeNetGraphs = "CraftSigmaTab.TreeNetGraphs.v1"
        case individualPlotRows = "CraftSigmaTab.IndividualPlotRows.v1"
        case multivariate = "CraftSigmaTab.Multivariate.v1"
        case reliability = "CraftSigmaTab.Reliability.v1"
    }

    // Minitab reads the tables. Craft restores the graph without a synthetic graph.json link.
    struct GraphSummary: Codable {
        let inputs: [String]
        let parameters: [String]
        let metrics: [AnalysisMetric]
        let bins: [HistogramBin]
        let graphs: [MinitabProjectGraph]?
        let series: TimeSeriesPlot.Result?

        static func command(_ run: AnalysisRun) -> String? {
            if let members = run.minitabGraphCommand?.members {
                let links = members.filter { $0.key.hasSuffix("/graph.json") }
                // Native Minitab documents start with Format. Only migrate the reduced Craft format.
                guard links.values.allSatisfy({ $0.starts(with: #"{"CmndsToGraphsheets":"#.utf8) }) else { return nil }
            }
            if !run.histogram.isEmpty { return "HIST" }
            if run.timeSeriesPlot.map(MinitabTimeSeriesWriting.writesGraph) == true { return "TSPLOT" }
            guard let graphs = run.minitabGraphs, !graphs.isEmpty else { return nil }
            if run.title == CategoryPlots.Kind.boxplot.title,
               graphs.allSatisfy({ $0.boxplots?.isEmpty == false }) { return "BOXPLOT" }
            guard run.minitabGraphCommand != nil else { return nil }
            if graphs.allSatisfy({ $0.timeSeries != nil }) { return "TSPLOT" }
            if run.title.hasPrefix("Гистограмма"), graphs.allSatisfy({ $0.histograms?.isEmpty == false && $0.marginalHistogram != true }) { return "HIST" }
            return nil
        }

        init(_ run: AnalysisRun) throws {
            inputs = run.inputs
            parameters = run.parameters
            metrics = run.metrics
            bins = run.histogram
            graphs = run.minitabGraphs
            series = run.timeSeriesPlot
            try validate()
        }

        func validate() throws {
            guard !bins.isEmpty || graphs?.isEmpty == false || series != nil,
                  metrics.allSatisfy({ $0.value.isFinite }), graphs?.allSatisfy(\.isValid) != false,
                  bins.isEmpty || MinitabProjectGraph.Histogram.Panel(label: "", bins: bins, fit: []).isValid,
                  bins.allSatisfy({ $0.count <= WorkbookReading.maxCells }),
                  bins.reduce(0, { $0 + $1.count }) <= WorkbookReading.maxCells else { throw WorkbookReading.archiveError }
            try series?.validate()
        }

        func appendTables(to tables: inout [MinitabProjectTable]) throws {
            func append(_ table: MinitabProjectTable) {
                if !tables.contains(table) { tables.append(table) }
            }
            func frequencies(_ bins: [HistogramBin], section: String?) {
                append(.init(section: section, title: "Интервалы и частоты",
                             headers: ["Нижняя граница", "Верхняя граница", "Частота"],
                             rows: bins.map { [.number($0.lower), .number($0.upper), .number(Double($0.count))] }))
            }
            if !bins.isEmpty { frequencies(bins, section: nil) }
            if let series {
                let rows = series.facets.flatMap(\.rows)
                // Match beta.2 tables when reopening a series that already supported STAMP.
                let scale = MinitabTimeSeriesWriting.supportsNative(series) ? nil : series.options.timeAxis.scale
                let fits = series.smoothers ?? []
                var headers = ["Строка"] + (scale?.titles ?? []) + series.series.map(\.name)
                for i in fits.indices {
                    headers += series.series.map { "LOWESS \(i + 1) · \($0.name)" }
                }
                guard headers.count <= 2048, rows.count <= WorkbookReading.maxCells / headers.count else {
                    throw Statistics.rangeError
                }
                append(.init(section: nil, title: "Значения временного ряда", headers: headers, rows: rows.map { index in
                    var cells = [Cell.number(Double(index + 1))]
                    if let scale {
                        cells += scale.labels(for: index + 1).map { $0.map(Cell.text) ?? .missing }
                    }
                    cells += series.series.map { $0.values.indices.contains(index) ? $0.values[index] : .missing }
                    for fit in fits {
                        cells += fit.values.map { $0[index].map(Cell.number) ?? .missing }
                    }
                    return cells
                }))
            }
            for graph in graphs ?? [] {
                for histogram in graph.histograms ?? [] where bins.isEmpty {
                    for panel in histogram.panels {
                        frequencies(panel.bins, section: panel.label.isEmpty ? graph.title : panel.label)
                    }
                }
                if let plot = graph.timeSeries, series == nil {
                    guard plot.values.count <= WorkbookReading.maxCells / 3 else { throw Statistics.rangeError }
                    append(.init(section: graph.title, title: "Значения временного ряда", headers: ["Строка", "Метка", plot.valueAxis],
                                 rows: plot.values.indices.map { index in
                        [.number(Double(plot.sourceRows?[index] ?? index + 1)), .text(plot.stamps[index]), .number(plot.values[index])]
                    }))
                }
                // CategoryPlots supplies the full group table, including observations outside the whiskers.
                if graph.boxplots?.isEmpty == false, !tables.contains(where: { $0.title == "Сводка по группам" }) {
                    throw SigmaError.invalid("Не найдена сводка по группам диаграммы размаха. Сохраните проект в .sigmatab.")
                }
            }
        }
    }

    struct Snapshot<Value: Codable>: Codable {
        let result: Value
        let historical: Bool

        func encodedText(treeBudget: BoostingTreeArchive.Budget? = nil) throws -> String {
            let encoder = JSONEncoder()
            encoder.userInfo[BoostingTreeArchive.budgetKey] = treeBudget
            let data = try encoder.encode(self)
            guard data.count <= WorkbookReading.maxFile else { throw Statistics.rangeError }
            return String(decoding: data, as: UTF8.self)
        }
    }

    struct TableSnapshot<Report: TabularReport>: Codable {
        let report: Report
        let inputs: [String]
        let parameters: [String]

        var tables: [MinitabProjectTable] {
            let context = (inputs + parameters).filter { !$0.isEmpty }
            guard !context.isEmpty else { return report.exportTables }
            let settings = MinitabProjectTable(section: nil, title: "Условия анализа", headers: ["Параметр"],
                                               rows: context.map { [.text($0)] })
            return [settings] + report.exportTables
        }
    }

    struct GageSnapshot: Codable {
        let study: GageRR.Result
        let metrics: [AnalysisMetric]

        func validate() throws {
            try study.validate()
            guard metrics.allSatisfy({ $0.value.isFinite }) else { throw WorkbookReading.archiveError }
        }
    }

    struct ARIMASnapshot: Codable {
        let model: ARIMA.Result
        let selection: AutomaticARIMA.Result?

        func validate() throws {
            try model.validate()
            try selection?.validate(model: model)
        }

        var exportTables: [MinitabProjectTable] {
            var tables: [MinitabProjectTable] = []
            if let selection, selection.options.tables.contains(.selection) {
                let rows: [[Cell]] = selection.candidates.prefix(30).enumerated().map { index, candidate in
                    [.number(Double(index + 1)), .text(candidate.orders.name), .number(candidate.logLikelihood),
                     candidate.aicc.map(Cell.number) ?? .missing, .number(candidate.aic), .number(candidate.bic)]
                }
                tables.append(.init(section: nil, title: "Подбор моделей", headers: ["№", "Модель", "LogLikelihood", "AICc", "AIC", "BIC"], rows: rows))
            }
            if !model.coefficients.isEmpty, selection?.options.tables.contains(.parameters) != false {
                let rows: [[Cell]] = model.coefficients.map { coefficient in
                    [.text(coefficient.name), .number(coefficient.value), coefficient.standardError.map(Cell.number) ?? .missing,
                     coefficient.t.map(Cell.number) ?? .missing, coefficient.p.map(Cell.number) ?? .missing]
                }
                tables.append(.init(section: nil, title: "Оценки параметров", headers: ["Параметр", "Оценка", "Ст. ошибка", "T", "P"], rows: rows))
            }
            if !model.forecasts.isEmpty, selection?.options.tables.contains(.forecasts) != false {
                let headers = ["Период", "Прогноз", "Нижняя граница", "Верхняя граница"]
                let rows: [[Cell]] = model.forecasts.map { [.number(Double($0.period)), .number($0.value), .number($0.lower), .number($0.upper)] }
                tables.append(.init(section: nil, title: "Прогноз", headers: headers, rows: rows))
                if let box = selection?.boxCox {
                    let original: [[Cell]] = box.forecasts.map {
                        [.number(Double($0.period)), $0.value.map(Cell.number) ?? .missing,
                         $0.lower.map(Cell.number) ?? .missing, $0.upper.map(Cell.number) ?? .missing]
                    }
                    tables.append(.init(section: nil, title: "Прогноз в исходных единицах", headers: headers, rows: original))
                }
            }
            return tables
        }
    }

    struct MultivariateSnapshot: TabularReport {
        let principalComponents: PrincipalComponents.Result?
        let principalComponentsPlot: PrincipalComponents.Plot?
        let factorAnalysis: FactorAnalysis.Result?
        let factorPlot: FactorAnalysis.Plot?
        let factorDetail: Int?
        let factorSorted: Bool?
        let factorCutoff: Double?
        let itemAnalysis: ItemAnalysis.Result?
        let clustering: HierarchicalClustering.Result?
        let discriminant: DiscriminantAnalysis.Result?
        let correspondence: CorrespondenceAnalysis.Result?
        let multipleCorrespondence: MultipleCorrespondence.Result?

        init?(_ run: AnalysisRun) {
            principalComponents = run.principalComponents
            principalComponentsPlot = run.principalComponentsPlot
            factorAnalysis = run.factorAnalysis
            factorPlot = run.factorPlot
            factorDetail = run.factorDetail
            factorSorted = run.factorSorted
            factorCutoff = run.factorCutoff
            itemAnalysis = run.itemAnalysis
            clustering = run.clustering
            discriminant = run.discriminant
            correspondence = run.correspondence
            multipleCorrespondence = run.multipleCorrespondence
            if !studies.contains(true) { return nil }
        }

        private var studies: [Bool] {
            [principalComponents != nil, factorAnalysis != nil, itemAnalysis != nil, clustering != nil,
             discriminant != nil, correspondence != nil, multipleCorrespondence != nil]
        }

        func validate() throws {
            guard studies.filter({ $0 }).count == 1,
                  principalComponents != nil || principalComponentsPlot == nil,
                  factorAnalysis != nil || (factorPlot == nil && factorDetail == nil && factorSorted == nil && factorCutoff == nil),
                  (0...3).contains(factorDetail ?? 3), (factorCutoff ?? 0) >= 0 else { throw WorkbookReading.archiveError }
            try principalComponents?.validate()
            try factorAnalysis?.validate()
            try itemAnalysis?.validate()
            try discriminant?.validate()
            try discriminant?.checkExportSize()
            try correspondence?.validate()
            try correspondence?.checkExportSize()
            try multipleCorrespondence?.validate()
            try multipleCorrespondence?.checkExportSize()
            try clustering?.validate()
            if let clustering {
                guard (0...2).contains(clustering.display.detail) else { throw WorkbookReading.archiveError }
                if clustering.display.detail == 2, clustering.grandCentroid != nil {
                    try clustering.finalPartition.checkExportSize(centers: true, extraCells: clustering.merges.count * 7 + 8)
                }
            }
        }

        var exportTables: [MinitabProjectTable] {
            if let principalComponents { return principalComponents.exportTables }
            if let factorAnalysis {
                return factorAnalysis.exportTables(detail: factorDetail ?? 3, sorted: factorSorted ?? false, cutoff: factorCutoff)
            }
            if let discriminant { return discriminant.exportTables }
            if let correspondence { return correspondence.exportTables }
            if let multipleCorrespondence { return multipleCorrespondence.exportTables }
            return itemAnalysis?.exportTables ?? clustering?.exportTables ?? []
        }
    }

    struct ReliabilitySnapshot: TabularReport {
        let warranty: WarrantyPrediction.Result?
        let parametric: ParametricGrowth.Result?
        let repairable: RepairableGrowth.Result?
        let probit: Probit.Result?
        let life: LifeRegression.Result?
        let cox: CoxRegression.Result?
        let identification: ReliabilityDistributionID.Result?
        let overview: ReliabilityDistributionOverview.Result?
        let lifeTest: ReliabilityLifeTest.Result?

        let demonstration: DemonstrationTestPlan.Result?
        let estimation: EstimationTestPlan.Result?
        let accelerated: AcceleratedTestPlan.Result?

        init?(_ run: AnalysisRun) {
            warranty = run.warrantyPrediction
            parametric = run.parametricGrowth
            repairable = run.repairableGrowth
            probit = run.probit
            life = run.lifeRegression
            cox = run.coxRegression
            identification = run.reliabilityDistributionID
            overview = run.reliabilityDistributionOverview
            lifeTest = run.reliabilityLifeTest
            demonstration = run.demonstrationTestPlan
            estimation = run.estimationTestPlan
            accelerated = run.acceleratedTestPlan
            if !hasGeneratedTables && identification == nil && overview == nil && lifeTest == nil { return nil }
        }

        var isStudy: Bool {
            warranty != nil || parametric != nil || repairable != nil || probit != nil || life != nil || cox != nil
        }

        var hasGeneratedTables: Bool {
            isStudy || demonstration != nil || estimation != nil || accelerated != nil
        }

        var inputs: [String] {
            if let warranty { return warranty.inputs }
            if let parametric { return parametric.inputs }
            if let repairable { return repairable.inputs }
            if let probit { return probit.inputs }
            if let life { return life.inputs }
            if let cox { return cox.inputs }
            if let estimation { return estimation.inputColumns }
            if let accelerated { return accelerated.inputColumns }
            return identification?.inputs ?? overview?.inputs ?? lifeTest?.overview.inputs ?? []
        }

        var exportTables: [MinitabProjectTable] {
            func study(_ name: String, _ confidence: Double, _ side: ReliabilityDistributionID.ConfidenceSide,
                       _ tables: [MinitabProjectTable]) -> [MinitabProjectTable] {
                let settings = MinitabProjectTable(section: nil, title: "Условия анализа",
                                                  headers: ["Модель или метод", "Доверие, %", "Интервал", "Столбцы"],
                                                  rows: [[.text(name), .number(100 * confidence), .text(side.rawValue),
                                                          .text(inputs.joined(separator: " · "))]])
                return [settings] + tables
            }
            if let warranty {
                return study(warranty.options.method.rawValue, warranty.options.confidence, warranty.options.confidenceSide, warranty.exportTables)
            }
            if let parametric {
                return study(parametric.options.method.rawValue, parametric.options.data.confidence, parametric.options.data.side, parametric.exportTables)
            }
            if let repairable {
                return study(RepairableGrowth.title, repairable.options.confidence, repairable.options.side, repairable.exportTables)
            }
            if let probit {
                return study(probit.options.distribution.rawValue, probit.options.confidence, probit.options.side, probit.exportTables)
            }
            if let life {
                return study(life.options.distribution.title, life.options.confidence, life.options.side, life.exportTables)
            }
            if let cox {
                return study(cox.options.ties.rawValue, cox.options.confidence, cox.options.side, cox.exportTables)
            }
            if let estimation { return estimation.exportTables }
            if let demonstration { return demonstration.exportTables }
            if let accelerated { return accelerated.exportTables }
            let counts: [(String, Int, Int, Int)]
            if let identification {
                counts = identification.samples.map { ($0.name, $0.failures, $0.censored, $0.missing) }
            } else {
                counts = (overview ?? lifeTest?.overview)?.samples.map { ($0.name, $0.failures, $0.censored, $0.missing) } ?? []
            }
            return [.init(section: nil, title: "Цензурирование",
                          headers: ["Выборка", "Отказы", "Цензурировано", "Пропуски"],
                          rows: counts.map { [.text($0.0), .number(Double($0.1)), .number(Double($0.2)), .number(Double($0.3))] })]
        }


        func validate() throws {
            guard [identification != nil, overview != nil, lifeTest != nil, demonstration != nil,
                   estimation != nil, accelerated != nil, warranty != nil, parametric != nil, repairable != nil,
                   probit != nil, life != nil, cox != nil].filter({ $0 }).count == 1 else {
                throw WorkbookReading.archiveError
            }
            try warranty?.validate()
            try parametric?.validate()
            try repairable?.validate()
            try probit?.validate()
            try life?.validate()
            try cox?.validate()
            try identification?.validate()
            try overview?.validate()
            try lifeTest?.validate()
            try demonstration?.validate()
            try estimation?.validate()
            try accelerated?.validate()
        }
    }

    enum AssistantAction: String {
        case fitScreening = "FITSCREENINGMODEL"
        case checklist = "PRE_EXPERIMENT_CHECKLIST.HTML"
        case printForm = "PRINT"
    }

    struct CommandDocument: Decodable { let Cmnds: [String] }
    struct GraphDocument: Decodable {
        struct Body: Decodable {
            struct FigureGroup: Decodable {
                private struct Region: Decodable {
                    let Show: Bool?
                    let OutputElements: [Keyed<Payload>]
                }
                private struct Figure: Decodable {
                    struct Layer: Decodable {
                        struct Rep: Decodable { let DataRepState: MinitabProjectGraph.DetectionScale? }
                        let GraphType: Int?
                        let DataReps: [Keyed<Rep>]?
                    }
                    let DataRepList: [Layer]?
                    let OutputElements: [Region]?
                    let classID: Int?
                    let index: Int?
                    let factorEffects: [MinitabProjectTable]?
                    let probabilityPlot: MinitabProjectGraph.ProbabilityPlot?
                    let residuals: [Double]?
                    let histogram: MinitabProjectGraph.Histogram?
                    let connectedCategories: MinitabProjectGraph.TimeSeries?
                    let scatter: MinitabResidualPlotDocument.Scatter?
                    let effectPareto: MinitabProjectGraph.EffectPareto?

                    private enum CodingKeys: CodingKey { case DataRepList, OutputElements, ClassId, Index }

                    init(from decoder: any Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        DataRepList = try? fields.decode([Layer].self, forKey: .DataRepList)
                        OutputElements = try? fields.decode([Region].self, forKey: .OutputElements)
                        classID = try? fields.decode(Int.self, forKey: .ClassId)
                        index = try? fields.decode(Int.self, forKey: .Index)
                        switch classID {
                        case 203: factorEffects = (try? MinitabCategoryPlotDocument.MainEffects(from: decoder))?.tables
                        case 243: factorEffects = (try? MinitabCategoryPlotDocument.Interactions(from: decoder))?.tables
                        default: factorEffects = nil
                        }
                        probabilityPlot = classID == 283 ? (try? MinitabProbabilityPlotDocument.Figure(from: decoder))?.plot : nil
                        residuals = probabilityPlot != nil ? (try? MinitabResidualPlotDocument.ProbabilitySource(from: decoder))?.residuals : nil
                        histogram = classID == 239 ? (try? MinitabHistogramDocument.FigureData(from: decoder))?.histogram : nil
                        connectedCategories = classID == 208
                            ? MinitabCategoryPlotDocument.LegacyBars.connectedCategories(from: decoder) : nil
                        scatter = classID == 279 || classID == 1382 || classID == 1331 ? try? MinitabResidualPlotDocument.Scatter(from: decoder) : nil
                        effectPareto = classID == 208 && OutputElements?.contains(where: { region in
                            region.Show != false && region.OutputElements.contains { $0.Value.Tag == "Legend of Factor Labels" }
                        }) == true ? (try? MinitabEffectParetoDocument(from: decoder))?.chart : nil
                    }
                }
                let reportCard: MinitabProjectGraph.ReportCard?
                let detectionScale: MinitabProjectGraph.DetectionScale?
                let probabilityPlots: [MinitabProjectGraph.ProbabilityPlot]
                let Figures: [String]?
                private let regions: [Region]
                private let embedded: [Figure]?
                private let rows: Int?
                private let columns: Int?

                var factorEffects: [MinitabProjectTable]? {
                    embedded?.count == 1 ? embedded?.first?.factorEffects : nil
                }

                var effectPareto: MinitabProjectGraph.EffectPareto? {
                    guard embedded?.count == 1 else { return nil }
                    return embedded?.first?.effectPareto
                }

                var connectedCategories: MinitabProjectGraph.TimeSeries? {
                    guard embedded?.count == 1, rows == 1, columns == 1 else { return nil }
                    return embedded?.first?.connectedCategories
                }

                var predictiveScatter: MinitabResidualPlotDocument.Scatter? {
                    guard embedded?.count == 1 else { return nil }
                    return embedded?.first?.scatter
                }

                var standaloneScatter: MinitabResidualPlotDocument.Scatter? {
                    guard rows == 1, columns == 1 else { return nil }
                    return predictiveScatter
                }

                func residualGrid(graphPath: String) -> (histogram: MinitabProjectGraph.Histogram, scatter: [MinitabProjectGraph.ResidualScatter])? {
                    guard rows == 2, columns == 2, let embedded, embedded.map(\.index) == Array(embedded.indices) else { return nil }
                    let classIDs = embedded.map(\.classID)
                    guard classIDs == [283, 279, 239, 279] || classIDs == [279, 239, 279] else { return nil }
                    let hasProbability = embedded.count == 4
                    let fitIndex = hasProbability ? 1 : 0
                    let origin = hasProbability ? "XCol" : "YCol"
                    let reference = "/" + graphPath + "/Graph/FigureList/0/Figures/0/GraphModels/0/\(origin)/WorksheetVar/WorksheetVarBody"
                    guard let residuals = hasProbability ? embedded[0].residuals : embedded[0].scatter?.residuals,
                          let histogram = embedded[fitIndex + 1].histogram,
                          let fits = embedded[fitIndex].scatter?.plot(residuals: residuals, reference: reference, connected: false),
                          let order = embedded[fitIndex + 2].scatter?.plot(residuals: residuals, reference: reference, connected: true) else { return nil }
                    return (histogram, [fits, order])
                }

                func tables(budget: inout Int) -> [MinitabProjectTable] {
                    var result: [MinitabProjectTable] = []
                    let chartRegions = effectPareto != nil ? embedded?.first?.OutputElements ?? [] : []
                    for region in regions + chartRegions where region.Show != false {
                        for element in region.OutputElements {
                            if let table = element.Value.table(section: nil, budget: &budget, inFigure: true) {
                                result.append(table)
                            }
                        }
                    }
                    return result
                }


                init(from decoder: any Decoder) throws {
                    let fields = try? decoder.container(keyedBy: CodingKeys.self)
                    regions = (try? fields?.decode([Region].self, forKey: .OutputElements)) ?? []
                    Figures = try? fields?.decode([String].self, forKey: .Figures)
                    embedded = try? fields?.decode([Figure].self, forKey: .Figures)
                    rows = try? fields?.decode(Int.self, forKey: .NumFigRows)
                    columns = try? fields?.decode(Int.self, forKey: .NumFigCols)
                    probabilityPlots = embedded?.prefix(16).compactMap(\.probabilityPlot) ?? []
                    reportCard = embedded?.flatMap { $0.OutputElements ?? [] }.filter { $0.Show != false }
                        .flatMap(\.OutputElements).compactMap { $0.Value.reportCard }.first
                    detectionScale = embedded?.flatMap { $0.DataRepList ?? [] }
                        .filter { $0.GraphType == 71 }.flatMap { $0.DataReps ?? [] }
                        .compactMap { $0.Value.DataRepState }.first { $0.isValid }
                }

                private enum CodingKeys: String, CodingKey { case Figures, OutputElements, NumFigRows, NumFigCols }
            }
            private struct Graphsheet: Decodable {
                let Columns: [MinitabHistogramDocument.FigureData.Column]?
            }
            let Title: String?
            let FigureList: [FigureGroup]?
            let AnnotationSet: MinitabBoxplotIntervalAnnotations.Set?
            private let graphsheets: [Graphsheet]?

            private enum CodingKeys: CodingKey { case Title, FigureList, AnnotationSet, Graphsheets }

            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                Title = try fields.decodeIfPresent(String.self, forKey: .Title)
                FigureList = try fields.decodeIfPresent([FigureGroup].self, forKey: .FigureList)
                AnnotationSet = try? fields.decode(MinitabBoxplotIntervalAnnotations.Set.self, forKey: .AnnotationSet)
                if FigureList?.count == 1, FigureList?.first?.standaloneScatter != nil {
                    graphsheets = try? fields.decode([Graphsheet].self, forKey: .Graphsheets)
                } else {
                    graphsheets = nil
                }
            }

            func graphsheetColumn(_ reference: String, graphPath: String) -> [Double]? {
                let prefix = "/" + graphPath + "/Graph/Graphsheets/"
                guard reference.hasPrefix(prefix), let graphsheets,
                      let path = reference.dropFirst(prefix.count).wholeMatch(of: #/([0-9]+)\/Columns\/([0-9]+)\/WorksheetVarBody/#),
                      let sheet = Int(path.1), graphsheets.indices.contains(sheet),
                      let columns = graphsheets[sheet].Columns, let column = Int(path.2), columns.indices.contains(column)
                else { return nil }
                return columns[column].values.NumericData
            }
        }
        struct GraphsheetLink: Decodable {
            let Value: String?

            init(from decoder: any Decoder) throws {
                let fields = try? decoder.container(keyedBy: CodingKeys.self)
                Value = try? fields?.decode(String.self, forKey: .Value)
            }

            private enum CodingKeys: String, CodingKey { case Value }
        }
        let Graph: Body
        let CmndsToGraphsheets: [GraphsheetLink]?

        var figurePaths: [String] {
            let direct = Graph.FigureList?.flatMap { $0.Figures ?? [] } ?? []
            // Split graphs can refer to their original graph's layout but have their own data.
            return direct.isEmpty ? CmndsToGraphsheets?.compactMap(\.Value) ?? [] : direct
        }
    }

    struct Command: Decodable {
        struct Extra: Decodable {
            let historical: String?
            enum CodingKeys: String, CodingKey { case historical = "CraftSigmaTab.Historical.v1" }
        }
        struct GroupLink: Decodable {
            let Title: String?
            let Uri: String?
        }
        struct Line: Decodable { let Original: String? }

        let Uri: String?
        let Id: String?
        let DependentColumns: [String]?
        let InputWorksheet: String?
        let OutputGroups: [GroupLink]?
        let CommandLines: [Line]?
        let ExtraInformation: Extra?

        private enum CodingKeys: String, CodingKey { case Uri, Id, InputWorksheet, DependentColumns, OutputGroups, CommandLines, ExtraInformation }

        init(from decoder: any Decoder) throws {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            Uri = try? fields?.decode(String.self, forKey: .Uri)
            Id = try? fields?.decode(String.self, forKey: .Id)
            DependentColumns = try? fields?.decode([String].self, forKey: .DependentColumns)
            InputWorksheet = try? fields?.decode(String.self, forKey: .InputWorksheet)
            OutputGroups = try? fields?.decode([GroupLink].self, forKey: .OutputGroups)
            CommandLines = try? fields?.decode([Line].self, forKey: .CommandLines)
            ExtraInformation = try? fields?.decode(Extra.self, forKey: .ExtraInformation)
        }
    }

    private struct Keyed<Element: Decodable>: Decodable { let Value: Element }
    private struct TextValue: Decodable {
        private struct NumberPart: Decodable {
            struct Number: Decodable { let Value: Double; let FormatType: Int; let DecimalPlaceCt: Int }
            let Key: Int
            let Value: Number
        }
        let Base: String?
        private let ClassId: Int?
        private let UseListDelimiter: Bool?
        private let LabelOnSeparateLine: Bool?
        private let MakeSubstitutions: Bool?
        private let SentenceValues: [NumberPart]?

        private enum CodingKeys: CodingKey { case Base, ClassId, UseListDelimiter, LabelOnSeparateLine, MakeSubstitutions, SentenceValues }
        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            Base = try? fields.decode(String.self, forKey: .Base)
            ClassId = try? fields.decode(Int.self, forKey: .ClassId)
            UseListDelimiter = try? fields.decode(Bool.self, forKey: .UseListDelimiter)
            LabelOnSeparateLine = try? fields.decode(Bool.self, forKey: .LabelOnSeparateLine)
            MakeSubstitutions = try? fields.decode(Bool.self, forKey: .MakeSubstitutions)
            SentenceValues = try? fields.decode([NumberPart].self, forKey: .SentenceValues)
        }

        var literalText: String? {
            guard ClassId == 402, MakeSubstitutions != true, let Base, !Base.isEmpty else { return nil }
            return Base
        }

        var hypothesisText: String? {
            guard let base = Base else { return nil }
            guard MakeSubstitutions == true || base.contains("%1") else { return base }
            guard ClassId == 397, MakeSubstitutions == true, base.hasSuffix("%1"),
                  !base.dropLast(2).contains("%"), let parts = SentenceValues, parts.count == 1,
                  let part = parts.first, part.Key == 1, part.Value.FormatType == 0,
                  part.Value.DecimalPlaceCt == -1, part.Value.Value.isFinite,
                  part.Value.Value != WorkbookReading.minitabMissingNumber else { return nil }
            let value = String(part.Value.Value)
            return String(base.dropLast(2)) + (value.hasSuffix(".0") ? String(value.dropLast(2)) : value)
        }

        func subsetText(listSeparator: String) -> String? {
            guard let base = Base, let parts = SentenceValues, !parts.isEmpty, parts.count <= WorkbookReading.maxCells,
                  parts.allSatisfy({ $0.Key == 1 && $0.Value.FormatType == 0 && $0.Value.DecimalPlaceCt == -1 }),
                  parts.allSatisfy({ $0.Value.Value.isFinite && $0.Value.Value >= 0 && $0.Value.Value <= Double(WorkbookReading.maxCells) && $0.Value.Value.rounded() == $0.Value.Value }) else { return Base }
            let numbers = parts.map { String(Int($0.Value.Value)) }
            if ClassId == 398, ["Results include specified rows:", "Results exclude specified rows:"].contains(base),
               UseListDelimiter == true, LabelOnSeparateLine == false,
               parts.allSatisfy({ $0.Value.Value >= 1 }) {
                return base + " " + numbers.joined(separator: listSeparator + " ")
            }
            if ClassId == 397, base == "%1 rows are excluded.", MakeSubstitutions == true, numbers.count == 1 {
                return numbers[0] + " rows are excluded."
            }
            return base
        }
    }
    private struct Header: Decodable { let Label: String; let SpanColumnCt: Int? }

    private struct TableColumn: Decodable {
        private struct SummaryCell: Decodable {
            let ClassId: Int
            let text: Keyed<TextValue>?
            let Value: Double?
            let FormattedLines: [String]?
            private enum CodingKeys: String, CodingKey { case ClassId, Value, FormattedLines, text = "String" }

            var cell: Cell? {
                switch ClassId {
                case 407:
                    guard let Value, Value.isFinite else { return nil }
                    return abs(Value) == WorkbookReading.minitabMissingNumber ? .missing : .number(Value)
                case 408:
                    guard let base = text?.Value.Base else { return nil }
                    return base.isEmpty ? .missing : .text(base)
                case 409:
                    guard let FormattedLines, !FormattedLines.isEmpty else { return nil }
                    let rendered = FormattedLines.joined(separator: "\n")
                    return rendered.isEmpty ? .missing : .text(rendered)
                default:
                    return nil
                }
            }
        }
        let ClassId: Int?
        let Tag: String?
        let SpanningLabelExists: Bool?
        let SpanningLabel: Header?
        let UnformattedLabels: [Header]?
        let Values: [Double]?
        let StringValues: [Keyed<TextValue>]?

        struct Icon: Decodable { let Key: Int }
        let Icons: [Icon]?
        private let Cells: [Keyed<SummaryCell>]?

        var reportText: [String]? {
            guard let Cells, Cells.allSatisfy({ $0.Value.ClassId == 409 && $0.Value.text?.Value.Base != nil }) else { return nil }
            return Cells.compactMap { $0.Value.text?.Value.Base }
        }

        func cells(allowSummaryCells: Bool = false, hypothesis: Bool = false) -> [Cell]? {
            if let Values, StringValues == nil {
                return Values.map { $0 == WorkbookReading.minitabMissingNumber ? .missing : .number($0) }
            }
            if let StringValues, Values == nil, StringValues.allSatisfy({ $0.Value.Base != nil }) {
                if hypothesis {
                    let labels = StringValues.compactMap(\.Value.hypothesisText)
                    guard labels.count == StringValues.count else { return nil }
                    return labels.map { $0.isEmpty ? .missing : .text($0) }
                }
                return StringValues.map { $0.Value.Base!.isEmpty ? .missing : .text($0.Value.Base!) }
            }
            if ClassId == 411, let Cells, Values == nil, StringValues == nil {
                let decoded = Cells.compactMap(\.Value.cell)
                return decoded.count == Cells.count ? decoded : nil
            }
            if allowSummaryCells, let Cells, Values == nil, StringValues == nil,
               Cells.allSatisfy({ $0.Value.ClassId == 408 && $0.Value.text?.Value.Base != nil }) {
                return Cells.map { $0.Value.text!.Value.Base!.isEmpty ? .missing : .text($0.Value.text!.Value.Base!) }
            }
            return nil
        }
    }

    private struct Payload: Decodable {
        struct SentencePart: Decodable {
            struct Content: Decodable { let Value: String }
            let Key: Int
            let Value: Content
        }
        let ClassId: Int
        let Title: TextValue?
        let Titles: [Keyed<TextValue>]?
        let TableCol: [Keyed<TableColumn>]?
        let Tag: String?
        let Destination: String?
        let LiveLinkingId: String?
        let Severity: Int?
        let Tables: [Payload]?
        let IsGroupedToPreviousTable: Bool?
        let IsNextTableGrouped: Bool?
        let Footnotes: [Keyed<TextValue>]?
        let Strings: [Keyed<TextValue>]?
        let Base: String?
        let UseListDelimiter: Bool?
        let LabelOnSeparateLine: Bool?
        let SentenceValues: [SentencePart]?

        func literalSentence(listSeparator: String) -> String? {
            guard ClassId == 398, let SentenceValues, !SentenceValues.isEmpty,
                  SentenceValues.allSatisfy({ $0.Key == 2 && !$0.Value.Value.isEmpty }) else { return nil }
            let values = SentenceValues.map(\.Value.Value).joined(separator: UseListDelimiter == true ? listSeparator + " " : " ")
            guard let Base, !Base.isEmpty else { return values }
            if LabelOnSeparateLine == true { return Base + "\n" + values }
            return Base + (Base.last?.isWhitespace == true ? "" : " ") + values
        }

        var reportCard: MinitabProjectGraph.ReportCard? {
            guard ClassId == 406, let cols = TableCol?.map(\.Value), cols.count == 3,
                  cols.allSatisfy({ $0.UnformattedLabels?.count == 1 }),
                  let icons = cols[1].Icons, !icons.isEmpty, icons.count <= WorkbookReading.maxCells / 3,
                  let checks = cols[0].reportText, let details = cols[2].reportText,
                  checks.count == icons.count, details.count == icons.count else { return nil }
            let rows = icons.indices.map { i in
                MinitabProjectGraph.ReportCard.Row(check: checks[i], status: icons[i].Key, detail: details[i])
            }
            return .init(headers: cols.compactMap { $0.UnformattedLabels?.first?.Label }, rows: rows)
        }

        func table(section: String?, budget: inout Int, recodeSummary: Bool = false, inFigure: Bool = false) -> MinitabProjectTable? {
            guard ClassId == 406, budget > 0, let columns = TableCol?.map(\.Value), !columns.isEmpty, columns.count <= 2_048 else { return nil }
            let footer = recodeSummary && Tag == "SummaryTableBottom" && columns.count == 2
            let labels: [String]
            if footer {
                labels = ["Параметр", "Значение"]
            } else if LiveLinkingId == "descriptive_stat_table_context_message_section",
                      columns.count >= 2, columns[columns.count - 2].SpanningLabelExists == true {
                let lower = columns[columns.count - 2], upper = columns[columns.count - 1]
                guard lower.Tag == "Lower Bound", upper.Tag == "Upper Bound",
                      lower.UnformattedLabels?.isEmpty == true, upper.UnformattedLabels?.isEmpty == true,
                      lower.SpanningLabel?.SpanColumnCt == 1, let caption = lower.SpanningLabel?.Label, !caption.isEmpty,
                      upper.SpanningLabelExists != true, let count = lower.Values?.count, count == upper.Values?.count,
                      columns.dropLast(2).allSatisfy({ $0.UnformattedLabels?.count == 1 }) else { return nil }
                labels = columns.dropLast(2).compactMap { $0.UnformattedLabels?.first?.Label }
                    + ["\(caption) · Lower Bound", "\(caption) · Upper Bound"]
            } else if columns.allSatisfy({ $0.UnformattedLabels?.isEmpty ?? true }) {
                // Older Minitab design summaries use alternating text and value columns with no headers.
                labels = Array(repeating: "", count: columns.count)
            } else {
                guard columns.allSatisfy({ $0.UnformattedLabels?.count == 1 }) else { return nil }
                labels = columns.compactMap { $0.UnformattedLabels?.first?.Label }
            }
            let hypothesis = LiveLinkingId == "hypothesis_table_test_table_group_context_message_section"
            let cells = columns.compactMap { $0.cells(allowSummaryCells: footer || inFigure, hypothesis: hypothesis) }
            guard cells.count == columns.count, let count = cells.map(\.count).max(),
                  (count > 0 || inFigure && labels.count == 1 && !labels[0].isEmpty), count <= budget / columns.count else { return nil }
            budget -= max(1, count * columns.count)
            let rows = (0..<count).map { row in cells.map { $0.indices.contains(row) ? $0[row] : .missing } }
            return MinitabProjectTable(section: section, title: Titles?.first?.Value.Base,
                                       headers: labels, rows: rows)
        }

        func aliasTables(section: String?, budget: inout Int) -> [MinitabProjectTable]? {
            guard ClassId == 1364, let Tables, Tables.map(\.Tag) == ["AliasHeader", "ALIAS"],
                  Tables.map(\.LiveLinkingId) == ["alias_header_table", "alias_table"],
                  Tables.map(\.IsGroupedToPreviousTable) == [false, true], Tables.map(\.IsNextTableGrouped) == [true, false],
                  Tables.allSatisfy({ $0.Footnotes?.isEmpty == true }),
                  let factors = Tables[0].TableCol?.map(\.Value), factors.count == 2,
                  let aliases = Tables[1].TableCol?.map(\.Value), aliases.count == 1,
                  factors[0].StringValues?.count == factors[1].StringValues?.count,
                  (factors + aliases).allSatisfy({ column in
                      column.ClassId == 410 && column.UnformattedLabels?.count == 1 &&
                          column.StringValues?.allSatisfy { $0.Value.literalText != nil } == true
                  }) else { return nil }
            var remaining = budget
            let tables = Tables.compactMap { $0.table(section: section, budget: &remaining) }
            guard tables.count == 2 else { return nil }
            budget = remaining
            return tables
        }

        func groupedTables(section: String?, budget: inout Int, recode: inout Bool) -> [MinitabProjectTable]? {
            guard ClassId == 1364, let Tables, Tables.count == 2 else { return nil }
            if Tables.first?.Tag == "AliasHeader" { return aliasTables(section: section, budget: &budget) }
            let first = Tables[0], second = Tables[1]
            if Tag == "", LiveLinkingId == "", Tables.allSatisfy({ $0.Tag == "" && $0.LiveLinkingId == "" }) {
                // A native sampling plan links its settings and probabilities without a named table group.
                guard first.IsGroupedToPreviousTable == false, first.IsNextTableGrouped == true,
                      second.IsGroupedToPreviousTable == true, second.IsNextTableGrouped == false,
                      let settings = first.TableCol?.map(\.Value), settings.map(\.ClassId) == [410, 412],
                      let count = settings[0].StringValues?.count, count >= 2, settings[1].Values?.count == count,
                      let values = second.TableCol?.map(\.Value), values.count >= 3,
                      let rows = values.first?.Values?.count,
                      values.allSatisfy({ $0.ClassId == 412 && $0.Values?.count == rows && $0.UnformattedLabels?.count == 1 }),
                      let notes = first.Footnotes, !notes.isEmpty, notes.count <= budget, second.Footnotes?.isEmpty == true
                else { return nil }
                let lines = notes.compactMap { $0.Value.literalText }
                var remaining = budget - notes.count
                guard lines.count == notes.count,
                      let plan = first.table(section: section, budget: &remaining),
                      let probabilities = second.table(section: section, budget: &remaining) else { return nil }
                budget = remaining
                let rules = MinitabProjectTable(section: section, title: nil, headers: ["Примечание"],
                                                 rows: lines.map { [.text($0)] })
                return [plan, rules, probabilities]
            }
            let summary = Tables.map(\.Tag) == ["SummaryTableTop", "SummaryTableBottom"]
            guard summary || (LiveLinkingId == "test_table_group_context_message_section" &&
                Tables.map(\.LiveLinkingId) == ["hypothesis_table_test_table_group_context_message_section",
                                               "statistics_table_test_table_group_context_message_section"]) else { return nil }
            var remaining = budget
            let tables = Tables.compactMap { $0.table(section: section, budget: &remaining, recodeSummary: summary) }
            guard tables.count == Tables.count else { return nil }
            if summary { recode = true }
            budget = remaining
            return tables
        }
    }

    private struct InlineGraph: Decodable {
        struct SeriesData: Decodable { let data: [[Double?]]; let Labels: [String] }
        struct Details: Decodable {
            struct Variables: Decodable {
                struct Variable: Decodable { let levels: [String] }
                let xAxis: [Variable]
                let yAxis: [Variable]?
            }
            let categoricalVariables: Variables
            let stack: Bool?
            let inverted: Bool?
            let tooltipLabel: String?
            let overlayColumnLabel: String?
        }
        struct Axis: Decodable { let Title: String?; let Opposite: Bool? }
        struct ScaleType: Decodable { let `Type`: Int }
        struct HeatData: Decodable {
            struct Bins: Decodable {
                let Start: Double
                let Interval: Double
                let Count: Int

                func index(_ midpoint: Double) -> Int? {
                    guard Interval > 0, Interval.isFinite else { return nil }
                    let index = (midpoint - Start) / Interval - 0.5
                    let nearest = index.rounded()
                    guard abs(nearest - index) <= 1e-6 else { return nil }
                    return Int(exactly: nearest)
                }
            }
            struct Bin: Decodable { let XMid: Double; let YMid: Double; let Statistic: Double? }
            let ClassId: Int
            let XBins: Bins
            let YBins: Bins
            let BinStatistics: [Bin]
        }
        struct Colors: Decodable {
            struct Scale: Decodable { let Min: Double; let Max: Double }
            let Range: Scale?
            let DivergingCenterValue: Double?
            let GradientType: Int?
        }

        let ClassId: Int
        let Title: String?
        let type: String?
        let Series: SeriesData?
        let heatData: HeatData?
        let ColorAxis: Colors?
        let ExtraInfo: Details?
        let XAxis: Axis?
        let YAxis: Axis?

        let parallel: ParallelCoordinates.NativePlot?
        struct BinInfo: Decodable {
            let frequenciesByBin: [Double]?
            let xAxisTransform, yAxisTransform: String?
            let xAxisLogBase, yAxisLogBase: Double?

            func valid(_ transform: String?, _ base: Double?) -> Bool {
                if let base { return transform == "log" && (2...10).contains(base) }
                return transform == nil
            }
        }
        let binInfo: BinInfo?
        let binLabel: String?
        let binSubtitle: String?

        func binnedTables(budget: inout Int) -> [MinitabProjectTable]? {
            guard let binLabel, let series = heatData, series.ClassId == 1386,
                  let x = XAxis?.Title, let y = YAxis?.Title,
                  let range = ColorAxis?.Range, ColorAxis?.GradientType == 0,
                  series.BinStatistics.count <= budget / 4 else { return nil }
            let frequencies = binInfo?.frequenciesByBin
            guard binLabel == "Mean" ? frequencies?.count == series.BinStatistics.count : frequencies == nil else { return nil }
            func axis(_ name: String, _ bins: HeatData.Bins, _ base: Double?) -> [Cell] {
                [.text(name), .number(bins.Start), .number(bins.Interval), .number(Double(bins.Count)),
                 base.map(Cell.number) ?? .missing]
            }
            let axes = [axis(x, series.XBins, binInfo?.xAxisLogBase), axis(y, series.YBins, binInfo?.yAxisLogBase),
                        [.text(binLabel), .number(range.Min), .number(range.Max),
                         .number(Double(GraphColorGradient.diverging.rawValue)), .missing]]
            var rows: [[Cell]] = []
            for (i, bin) in series.BinStatistics.enumerated() {
                guard let ix = series.XBins.index(bin.XMid), let iy = series.YBins.index(bin.YMid),
                      let value = bin.Statistic else { return nil }
                rows.append([.number(Double(ix)), .number(Double(iy)), .number(frequencies?[i] ?? value), .number(value)])
            }
            let label = [Title, binSubtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return BinnedScatterPlot.frequencyTables(title: label.isEmpty ? nil : label, axes: axes,
                                                      bins: rows, budget: &budget)
        }

        var bars: MinitabProjectGraph.Bars? {
            guard type == "barchart", let Series,
                  let categories = ExtraInfo?.categoricalVariables.xAxis.first?.levels else { return nil }
            let labels = Series.Labels.isEmpty && Series.data.count == 1
                ? [YAxis?.Title ?? "Значение"] : Series.Labels
            let result = MinitabProjectGraph.Bars(categories: categories, labels: labels, values: Series.data,
                                                  categoryAxis: XAxis?.Title ?? "", valueAxis: YAxis?.Title ?? "",
                                                  stacked: ExtraInfo?.stack == true,
                                                  seriesAxis: ExtraInfo?.overlayColumnLabel, horizontal: ExtraInfo?.inverted)
            return result.isValid ? result : nil
        }

        var heatmap: MinitabProjectGraph.Heatmap? {
            guard type == "heatmap", let heatData, heatData.ClassId == 1386,
                  let axes = ExtraInfo?.categoricalVariables, axes.xAxis.count == 1, let y = axes.yAxis, y.count == 1,
                  let columns = axes.xAxis.first?.levels, let rows = y.first?.levels,
                  heatData.XBins.Count == columns.count, heatData.YBins.Count == rows.count,
                  heatData.BinStatistics.count <= 2_048 else { return nil }
            var tiles: [MinitabProjectGraph.Heatmap.Tile] = []
            for bin in heatData.BinStatistics {
                guard let value = bin.Statistic, value != WorkbookReading.minitabMissingNumber else { continue }
                guard let x = heatData.XBins.index(bin.XMid), let y = heatData.YBins.index(bin.YMid) else { return nil }
                tiles.append(.init(x: x, y: y, value: value))
            }
            guard let low = tiles.map(\.value).min(), let high = tiles.map(\.value).max() else { return nil }
            let heatmap = MinitabProjectGraph.Heatmap(columns: columns, rows: rows, tiles: tiles,
                columnAxis: XAxis?.Title ?? "", rowAxis: YAxis?.Title ?? "", statistic: ExtraInfo?.tooltipLabel ?? "",
                low: ColorAxis?.Range?.Min ?? low, high: ColorAxis?.Range?.Max ?? high,
                center: ColorAxis?.DivergingCenterValue, upperXAxis: XAxis?.Opposite == true,
                diverging: ColorAxis?.GradientType == 0 ? true : nil)
            return heatmap.isValid ? heatmap : nil
        }

        enum CodingKeys: String, CodingKey {
            case ClassId, Title, Subtitle, Series, ExtraInfo, XAxis, YAxis, ColorAxis, Legend, ZAxis
            case type = "Type"
        }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            ClassId = try fields.decode(Int.self, forKey: .ClassId)
            guard ClassId == 1384 else { throw WorkbookReading.archiveError }
            Title = try? fields.decode(String.self, forKey: .Title)
            type = try? fields.decode(String.self, forKey: .type)
            Series = type == "barchart" ? try? fields.decode(SeriesData.self, forKey: .Series) : nil
            parallel = type == "parallel_plot" ? try? ParallelCoordinates.NativePlot(from: decoder) : nil
            if type == "binned_scatterplot",
               let label = (try? fields.decode(Axis.self, forKey: .Legend))?.Title,
               label == "N" || label == "Mean",
               (try? fields.decode(ScaleType.self, forKey: .XAxis).Type) == 0,
               (try? fields.decode(ScaleType.self, forKey: .YAxis).Type) == 0,
               (try? fields.decodeNil(forKey: .ZAxis)) == true {
                binInfo = try fields.decodeIfPresent(BinInfo.self, forKey: .ExtraInfo)
                if let info = binInfo {
                    guard info.valid(info.xAxisTransform, info.xAxisLogBase),
                          info.valid(info.yAxisTransform, info.yAxisLogBase) else { throw WorkbookReading.archiveError }
                }
                binSubtitle = try? fields.decode(String.self, forKey: .Subtitle)
                binLabel = label
            } else {
                binInfo = nil
                binSubtitle = nil
                binLabel = nil
            }
            heatData = type == "heatmap" || binLabel != nil ? try? fields.decode(HeatData.self, forKey: .Series) : nil
            ColorAxis = try? fields.decode(Colors.self, forKey: .ColorAxis)
            ExtraInfo = try? fields.decode(Details.self, forKey: .ExtraInfo)
            XAxis = try? fields.decode(Axis.self, forKey: .XAxis)
            YAxis = try? fields.decode(Axis.self, forKey: .YAxis)
        }
    }

    struct ReportObject {
        enum Content {
            case table(MinitabProjectTable)
            case graph(MinitabProjectGraph)
        }
        let id: String
        let content: Content
    }

    // Unlike a rendered table, the original MPX stores depths and leaves as
    // format strings with typed arguments. Keep leading zeros in the leaves.
    private struct StemTable: Decodable {
        struct Sentence: Decodable {
            let Base: String
            let MakeSubstitutions: Bool
            let SentenceValues: [Argument]

            struct Argument: Decodable {
                let value: Cell
                private enum CodingKeys: CodingKey { case Key, Value }

                init(from decoder: any Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    switch try fields.decode(Int.self, forKey: .Key) {
                    case 1: value = .number(try fields.decode(Keyed<Double>.self, forKey: .Value).Value)
                    case 2: value = .text(try fields.decode(Keyed<String>.self, forKey: .Value).Value)
                    default: value = .missing
                    }
                }
            }

            var argument: Cell? {
                MakeSubstitutions && SentenceValues.count == 1 ? SentenceValues[0].value : nil
            }
        }

        struct Column: Decodable {
            struct Entry: Decodable {
                let String: Keyed<Sentence>?
                let Value: Double?
            }
            let Tag: String
            let Cells: [Keyed<Entry>]?
            let StringValues: [Keyed<Sentence>]?
        }

        let TableCol: [Keyed<Column>]
        let Titles: [Keyed<Sentence>]
        let Footnotes: [Keyed<Sentence>]

        func table(section: String?, budget: inout Int) -> MinitabProjectTable? {
            guard TableCol.map(\.Value.Tag) == ["CountsToMedian", "Stems", "Leaves"],
                  let depths = TableCol[0].Value.Cells, !depths.isEmpty, depths.count <= budget / 3,
                  let stems = TableCol[1].Value.Cells, let leaves = TableCol[2].Value.StringValues,
                  depths.count == stems.count, stems.count == leaves.count,
                  let title = Titles.first?.Value, title.MakeSubstitutions, title.SentenceValues.count == 2,
                  case .text(let name) = title.SentenceValues[0].value,
                  let count = title.SentenceValues[1].value.number.flatMap(Int.init(exactly:)), count > 0,
                  let unit = Footnotes.first?.Value.argument?.number, unit.isFinite, unit > 0 else { return nil }
            var rows: [[Cell]] = []
            var leafCount = 0
            for i in depths.indices {
                guard let depth = depths[i].Value.String?.Value,
                      let n = depth.argument?.number.flatMap(Int.init(exactly:)), (0...count).contains(n),
                      let rawStem = stems[i].Value.Value, let stem = Int(exactly: rawStem),
                      leaves[i].Value.Base == "%1", case .text(let digits) = leaves[i].Value.argument,
                      digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
                let format = depth.Base.trimmingCharacters(in: .whitespaces)
                guard format == "%1" || format == "(%1)" else { return nil }
                leafCount += digits.utf8.count
                let label = stem == 0 && rawStem.sign == .minus ? "-0" : String(stem)
                rows.append([.text(format == "%1" ? String(n) : "(\(n))"), .text(label),
                             digits.isEmpty ? .missing : .text(digits)])
            }
            guard leafCount == count else { return nil }
            budget -= rows.count * 3
            return .init(section: section, title: "\(name) · N = \(count) · Единица листа = \(unit)",
                         headers: ["Глубина", "Стебель", "Листья"], rows: rows)
        }
    }

    private struct Node: Decodable {
        private struct Identity: Decodable { let GUID: String? }

        let Data: Payload?
        let stemTable: StemTable?
        let Outputs: [Node]
        let Visible: Bool?
        let GraphDoc: String?
        let guid: String?
        let inlineGraph: InlineGraph?
        var reportGUID: String? { guid.flatMap(UUID.init(uuidString:)).map { $0.uuidString.lowercased() } }

        enum CodingKeys: String, CodingKey { case Data, Outputs, Visible, GraphDoc }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            Data = try? fields.decode(Payload.self, forKey: .Data)
            stemTable = Data?.Tag == "StemAndLeafTable" && Data?.ClassId == 406
                ? try? fields.decode(StemTable.self, forKey: .Data) : nil
            Outputs = try fields.decodeIfPresent([Node].self, forKey: .Outputs) ?? []
            Visible = try fields.decodeIfPresent(Bool.self, forKey: .Visible)
            GraphDoc = try fields.decodeIfPresent(String.self, forKey: .GraphDoc)
            guid = (try? fields.decode(Identity.self, forKey: .Data))?.GUID
            inlineGraph = Data == nil || Data?.ClassId == 1384 ? try? fields.decode(InlineGraph.self, forKey: .Data) : nil
        }

        func collectActions(into actions: inout Set<AssistantAction>) {
            guard Visible != false else { return }
            if Data?.ClassId == 1367, let name = Data?.Destination, let action = AssistantAction(rawValue: name) {
                actions.insert(action)
            }
            for child in Outputs { child.collectActions(into: &actions) }
        }

        func collect(section: String?, listSeparator: String, tables: inout [MinitabProjectTable], graphs: inout [MinitabProjectGraph],
                     text: inout [String], reportObjects: inout [ReportObject]?, complete: inout Bool, recode: inout Bool,
                     budget: inout Int, linkedGraph: (String) -> MinitabProjectGraph?) {
            guard Visible != false else { return }
            let heading = Data?.ClassId == 1365 ? Data?.Title?.Base ?? section : section
            if let group = Data?.groupedTables(section: heading, budget: &budget, recode: &recode) {
                tables += group
            } else if let table = stemTable?.table(section: heading, budget: &budget)
                        ?? Data?.table(section: heading, budget: &budget) {
                tables.append(table)
                if let id = reportGUID { reportObjects?.append(.init(id: id, content: .table(table))) }
            } else if Data?.ClassId == 403, let strings = Data?.Strings, !strings.isEmpty,
                      strings.allSatisfy({ $0.Value.Base != nil }) {
                text += strings.compactMap { Data?.LiveLinkingId == "subset_info" ? $0.Value.subsetText(listSeparator: listSeparator) : $0.Value.Base }
            } else if let sentence = Data?.literalSentence(listSeparator: listSeparator) {
                text.append(sentence)
            } else if let path = GraphDoc, !path.isEmpty, let graph = linkedGraph(path) {
                graphs.append(graph)
                if let id = reportGUID { reportObjects?.append(.init(id: id, content: .graph(graph))) }
            } else if let inlineGraph {
                var graph = MinitabProjectGraph(title: inlineGraph.Title ?? "", bars: inlineGraph.bars, heatmap: inlineGraph.heatmap)
                if let table = inlineGraph.parallel?.table { graph.tables = [table] }
                if let panel = inlineGraph.binnedTables(budget: &budget) {
                    tables += panel
                } else {
                    graphs.append(graph)
                }
                if let id = reportGUID { reportObjects?.append(.init(id: id, content: .graph(graph))) }
            } else if Outputs.isEmpty {
                complete = false
            } else if Data?.ClassId != 1365 {
                complete = false
            }
            for child in Outputs {
                child.collect(section: heading, listSeparator: listSeparator, tables: &tables, graphs: &graphs, text: &text,
                              reportObjects: &reportObjects, complete: &complete,
                              recode: &recode, budget: &budget, linkedGraph: linkedGraph)
            }
        }
    }

    private let Outputs: [Node]
    private let errorText: String?
    fileprivate var savedAliasTables: [MinitabProjectTable]? {
        var budget = WorkbookReading.maxCells
        let pairs = Outputs.compactMap { node in
            node.Visible == false ? nil : node.Data?.aliasTables(section: nil, budget: &budget)
        }
        return pairs.count == 1 ? pairs.first : nil
    }

    fileprivate var binnedTitlesWithoutSubtitles: [String?] {
        Outputs.compactMap { $0.Visible == false ? nil : $0.inlineGraph }
            .filter { $0.binLabel != nil }.map { $0.Title == "" ? nil : $0.Title }
    }

    var reportOutputIDs: [String] {
        func eligible(_ node: Node) -> [String] {
            guard node.Visible != false else { return [] }
            let reportable = node.Data?.ClassId == 406 || node.inlineGraph != nil || node.GraphDoc?.isEmpty == false
            let id = reportable ? node.reportGUID : nil
            return [id].compactMap { $0 } + node.Outputs.flatMap(eligible)
        }
        return Outputs.flatMap(eligible)
    }
    private(set) var fittedLine: Snapshot<FittedLine.Result>?
    private(set) var attributeAgreement: Snapshot<AttributeAgreement.Result>?
    private(set) var gageLinearity: Snapshot<GageLinearity.Result>?
    private(set) var typeOneGage: Snapshot<TableSnapshot<TypeOneGage.Result>>?
    private(set) var emp: Snapshot<TableSnapshot<EMP.Result>>?
    private(set) var adf: Snapshot<TableSnapshot<AugmentedDickeyFuller.Result>>?
    private(set) var boxCoxTimeSeries: Snapshot<TableSnapshot<TimeSeriesBoxCox.Result>>?
    private(set) var attributeCapability: Snapshot<TableSnapshot<AttributeCapability.Result>>?
    private(set) var nonparametricCapability: Snapshot<TableSnapshot<NonparametricCapability.Result>>?
    private(set) var nonnormalCapability: Snapshot<TableSnapshot<NonnormalCapability.Result>>?
    private(set) var johnson: Snapshot<TableSnapshot<JohnsonTransformation.Result>>?
    private(set) var distributionIdentification: Snapshot<TableSnapshot<DistributionIdentification.Result>>?
    private(set) var automatedCapability: Snapshot<TableSnapshot<AutomatedCapability.Result>>?
    private(set) var attributeGage: Snapshot<TableSnapshot<AttributeGage.Result>>?
    private(set) var expandedGage: Snapshot<TableSnapshot<ExpandedGage.Result>>?
    private(set) var toleranceIntervals: Snapshot<TableSnapshot<ToleranceIntervals.Result>>?
    private(set) var acceptanceSampling: Snapshot<TableSnapshot<AcceptanceSampling.Result>>?
    private(set) var variableAcceptanceSampling: Snapshot<TableSnapshot<VariableAcceptanceSampling.Result>>?
    private(set) var acceptanceDecision: Snapshot<TableSnapshot<VariableAcceptanceSampling.Decision>>?
    private(set) var gageRR: Snapshot<GageSnapshot>?
    private(set) var gageRunChart: Snapshot<GageRunChart.Result>?
    private(set) var trendAnalysis: Snapshot<TrendAnalysis.Result>?
    private(set) var seasonalDecomposition: Snapshot<SeasonalDecomposition.Result>?
    private(set) var doubleExponential: Snapshot<DoubleExponential.Result>?
    private(set) var kMeans: Snapshot<KMeans.Result>?
    private(set) var correlations: Snapshot<SeriesCorrelations.Result>?
    private(set) var movingAverage: Snapshot<MovingAverage.Result>?
    private(set) var singleExponential: Snapshot<SingleExponential.Result>?
    private(set) var holtWinters: Snapshot<HoltWinters.Result>?
    private(set) var arima: Snapshot<ARIMASnapshot>?
    struct NativeMARSAlternative: Codable {
        let model: MinitabMARSScoring
        let graphs: [MinitabProjectGraph]?
        let parameters: [String]
        let metrics: [AnalysisMetric]

        func validate() throws {
            guard model.alternativeIndex != nil, graphs?.allSatisfy(\.isValid) != false,
                  metrics.allSatisfy({ $0.value.isFinite }) else { throw WorkbookReading.archiveError }
            try model.validate()
        }
    }

    private(set) var marsRegression: Snapshot<MARSRegression.Result>?
    private(set) var automaticRegression: Snapshot<AutomaticRegression.Archive>?
    private(set) var automaticClassification: Snapshot<AutomaticClassification.Archive>?
    private(set) var nativeMARSAlternative: Snapshot<NativeMARSAlternative>?
    private(set) var graphSummary: Snapshot<GraphSummary>?
    private(set) var stratifiedTimeSeries: Snapshot<TimeSeriesPlot.Result>?
    private(set) var normalCapability: Snapshot<NormalCapability.Result>?
    private(set) var moodMedian: Snapshot<MoodMedianTest.Result>?
    private(set) var oneSample: Snapshot<TableSnapshot<OneSampleNonparametrics.Report>>?
    private(set) var generalizedModel: Snapshot<TableSnapshot<StoredGeneralizedModel>>?
    private(set) var batchPrediction: Snapshot<TableSnapshot<GeneralizedPredictionBatch>>?
    private(set) var mixedPrediction: Snapshot<TableSnapshot<MixedEffectsModel.PredictionReport>>?
    private(set) var rankTest: Snapshot<TableSnapshot<RankTests.Result>>?
    private(set) var friedman: Snapshot<TableSnapshot<FriedmanTest.Result>>?
    private(set) var factorialAnalysis: Snapshot<FactorialAnalysis.Result>?
    private(set) var binaryDesign: Snapshot<BinaryFactorialAnalysis.Result>?
    private(set) var surfaceGrid: Snapshot<TableSnapshot<ResponseSurfaceGrid>>?
    private(set) var surfaceAnalysis: Snapshot<TableSnapshot<ResponseSurfaceAnalysis.Report>>?
    private(set) var binaryFactorial: Snapshot<TableSnapshot<BinaryFactorialAnalysis.Result>>?
    private(set) var oneWayANOVA: Snapshot<OneWayANOVA.Result>?
    private(set) var responseOptimization: Snapshot<ResponseOptimizer.Result>?
    private(set) var predictiveOptimization: Snapshot<PredictiveResponseOptimizer.Profile>?
    private(set) var predictiveModelDiagram: Snapshot<[String]>?
    private(set) var mixedEffectsModel: Snapshot<MixedEffectsModel.PredictionModel>?
    private(set) var cartClassification: Snapshot<AnalysisRun.CARTArchive>?
    private(set) var treeNetRegression: Snapshot<TreeNetRegression.StoredModel>?
    private(set) var treeNetClassification: Snapshot<TreeNetClassification.Model>?
    private(set) var randomForestRegression: Snapshot<TreeNetRegression.StoredModel>?
    private(set) var randomForestClassification: Snapshot<RandomForestClassification.Model>?
    private(set) var treeNetGraphs: Snapshot<[MinitabProjectGraph]>?
    private(set) var individualPlotRows: Snapshot<[String: MinitabProjectGraph.IndividualValuePlot.SourceRows]>?
    private(set) var multivariate: Snapshot<TableSnapshot<MultivariateSnapshot>>?
    private(set) var reliability: Snapshot<ReliabilitySnapshot>?
    var timeSeriesMetadata: (title: String, variable: String, actual: [Double?], parameters: [String],
                             metrics: [AnalysisMetric], historical: Bool)? {
        if let trendAnalysis {
            let result = trendAnalysis.result
            return (result.options.title, result.variable, result.actual, [result.options.model.label],
                    result.reportMetrics, trendAnalysis.historical)
        }
        if let seasonalDecomposition {
            let result = seasonalDecomposition.result
            return (result.options.title, result.variable, result.actual, result.reportParameters,
                    result.reportMetrics, seasonalDecomposition.historical)
        }
        if let doubleExponential {
            let result = doubleExponential.result
            return (result.options.title, result.variable, result.actual, result.reportParameters,
                    result.reportMetrics, doubleExponential.historical)
        }
        if let movingAverage {
            let result = movingAverage.result
            return (result.options.title, result.variable, result.actual, result.reportParameters,
                    result.reportMetrics, movingAverage.historical)
        }
        if let singleExponential {
            let result = singleExponential.result
            return (result.options.title, result.variable, result.actual, result.reportParameters,
                    result.reportMetrics, singleExponential.historical)
        }
        if let holtWinters {
            let result = holtWinters.result
            return (result.options.title, result.variable, result.actual, result.reportParameters,
                    result.reportMetrics, holtWinters.historical)
        }
        if let arima {
            let model = arima.result.model
            if let selection = arima.result.selection {
                let outcome = AutomaticARIMA.Outcome(selection: selection, model: model)
                return (outcome.reportTitle, model.variable, selection.boxCox?.actual ?? model.actual, outcome.reportParameters,
                        outcome.reportMetrics, arima.historical)
            }
            return (model.options.orders.name, model.variable, model.actual, model.reportParameters,
                    model.reportMetrics, arima.historical)
        }
        return nil
    }

    func nativeGage(_ data: Data, key: String, command: Command?, source: Worksheet?,
                    columns: [String]?, lines: [String]?) -> GageRunChart.Result? {
        guard let columns, (3...4).contains(columns.count), let lines,
              let command, command.OutputGroups?.count == 1, command.ExtraInformation?.historical != "true",
              !damagedSnapshot, gageRunChart == nil,
              let source, let identity = source.minitabIdentity, let sheet = identity.id, command.InputWorksheet == sheet,
              let dependencies = command.DependentColumns, dependencies.count == columns.count,
              zip(columns, dependencies).allSatisfy({ identity.columns[$0]?.lowercased() == $1.lowercased() }),
              command.CommandLines?.count == lines.count, command.CommandLines?.compactMap(\.Original) == lines
        else { return nil }
        return MinitabCategoryPlotDocument.Gage.restore(data, path: String(key.dropLast(5)), lines: lines,
                                                       source: source, columns: columns)
    }

    var hasSnapshot: Bool {
        fittedLine != nil || attributeAgreement != nil || gageLinearity != nil || gageRunChart != nil || gageRR != nil
            || adf != nil || boxCoxTimeSeries != nil
            || attributeCapability != nil
            || nonparametricCapability != nil
            || nonnormalCapability != nil
            || johnson != nil || distributionIdentification != nil || automatedCapability != nil
            || attributeGage != nil || expandedGage != nil || multivariate != nil
            || typeOneGage != nil || emp != nil || toleranceIntervals != nil
            || acceptanceSampling != nil || variableAcceptanceSampling != nil || acceptanceDecision != nil
            || trendAnalysis != nil || seasonalDecomposition != nil || doubleExponential != nil || graphSummary != nil || stratifiedTimeSeries != nil
            || kMeans != nil || correlations != nil || movingAverage != nil || singleExponential != nil || holtWinters != nil || arima != nil || marsRegression != nil
            || nativeMARSAlternative != nil || automaticRegression != nil || automaticClassification != nil
            || normalCapability != nil || moodMedian != nil || oneSample != nil || factorialAnalysis != nil || oneWayANOVA != nil
            || rankTest != nil || friedman != nil || generalizedModel != nil || batchPrediction != nil || mixedPrediction != nil
            || responseOptimization != nil || predictiveOptimization != nil || predictiveModelDiagram != nil || mixedEffectsModel != nil || binaryDesign != nil
            || surfaceGrid != nil || surfaceAnalysis != nil || binaryFactorial != nil || reliability != nil
            || cartClassification != nil || treeNetRegression != nil || treeNetClassification != nil || treeNetGraphs != nil
            || randomForestRegression != nil || randomForestClassification != nil
    }
    private(set) var damagedSnapshot = false
    private let treeBudget: BoostingTreeArchive.Budget
    private let listSeparator: String

    private enum CodingKeys: CodingKey { case Outputs, ExtraInformation, ListSeparator, ErrorText }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        Outputs = try fields.decode([Node].self, forKey: .Outputs)
        errorText = try? fields.decode(String.self, forKey: .ErrorText)
        let separator = (try? fields.decode(String.self, forKey: .ListSeparator)) ?? ","
        listSeparator = separator.unicodeScalars.count == 1 ? separator : ","
        let extra = try? fields.nestedContainer(keyedBy: ExtraKey.self, forKey: .ExtraInformation)
        treeBudget = decoder.userInfo[BoostingTreeArchive.budgetKey] as? BoostingTreeArchive.Budget ?? .init()
        decodeReportSnapshots(extra)
        decodeModelSnapshots(extra)
        damagedSnapshot = hasDamagedSnapshot(extra)
    }

    private typealias SnapshotFields = KeyedDecodingContainer<ExtraKey>

    private func decodeSnapshot<Value: Codable>(_ key: ExtraKey, in extra: SnapshotFields?,
                                                validate: (Value) throws -> Void) -> Snapshot<Value>? {
        guard let text = try? extra?.decode(String.self, forKey: key),
              text.utf8.count <= WorkbookReading.maxFile else { return nil }
        let decoder = JSONDecoder()
        decoder.userInfo[BoostingTreeArchive.budgetKey] = treeBudget
        guard let snapshot = try? decoder.decode(Snapshot<Value>.self, from: Data(text.utf8)),
              (try? validate(snapshot.result)) != nil else { return nil }
        return snapshot
    }

    private func decodeReportSnapshots(_ extra: SnapshotFields?) {
        fittedLine = decodeSnapshot(.fittedLine, in: extra) { try $0.validate() }
        attributeAgreement = decodeSnapshot(.attributeAgreement, in: extra) { try $0.validate() }
        gageLinearity = decodeSnapshot(.gageLinearity, in: extra) { try $0.validate() }
        typeOneGage = decodeSnapshot(.typeOneGage, in: extra) { try $0.report.validate() }
        emp = decodeSnapshot(.emp, in: extra) { try $0.report.validate() }
        adf = decodeSnapshot(.adf, in: extra) { try $0.report.validate() }
        boxCoxTimeSeries = decodeSnapshot(.boxCoxTimeSeries, in: extra) { try $0.report.validate() }
        attributeCapability = decodeSnapshot(.attributeCapability, in: extra) { try $0.report.validate() }
        nonparametricCapability = decodeSnapshot(.nonparametricCapability, in: extra) { try $0.report.validate() }
        nonnormalCapability = decodeSnapshot(.nonnormalCapability, in: extra) { try $0.report.validate() }
        johnson = decodeSnapshot(.johnson, in: extra) { try $0.report.validate() }
        distributionIdentification = decodeSnapshot(.distributionIdentification, in: extra) { try $0.report.validate() }
        automatedCapability = decodeSnapshot(.automatedCapability, in: extra) { try $0.report.validate() }
        attributeGage = decodeSnapshot(.attributeGage, in: extra) { try $0.report.validate() }
        expandedGage = decodeSnapshot(.expandedGage, in: extra) { try $0.report.validate() }
        toleranceIntervals = decodeSnapshot(.toleranceIntervals, in: extra) { try $0.report.validate() }
        acceptanceSampling = decodeSnapshot(.acceptanceSampling, in: extra) { try $0.report.validate() }
        variableAcceptanceSampling = decodeSnapshot(.variableAcceptanceSampling, in: extra) { try $0.report.validate() }
        acceptanceDecision = decodeSnapshot(.acceptanceDecision, in: extra) { try $0.report.validate() }
        gageRR = decodeSnapshot(.gageRR, in: extra) { try $0.validate() }
        gageRunChart = decodeSnapshot(.gageRunChart, in: extra) { try $0.validate() }
        trendAnalysis = decodeSnapshot(.trendAnalysis, in: extra) { try $0.validate() }
        seasonalDecomposition = decodeSnapshot(.seasonalDecomposition, in: extra) { try $0.validate() }
        doubleExponential = decodeSnapshot(.doubleExponential, in: extra) { try $0.validate() }
        kMeans = decodeSnapshot(.kMeans, in: extra) { try $0.validate() }
        correlations = decodeSnapshot(.correlations, in: extra) { try $0.validate() }
        movingAverage = decodeSnapshot(.movingAverage, in: extra) { try $0.validate() }
        singleExponential = decodeSnapshot(.singleExponential, in: extra) { try $0.validate() }
        holtWinters = decodeSnapshot(.holtWinters, in: extra) { try $0.validate() }
        arima = decodeSnapshot(.arima, in: extra) { try $0.validate() }
        marsRegression = decodeSnapshot(.marsRegression, in: extra) { try $0.validate() }
        automaticRegression = decodeSnapshot(.automaticRegression, in: extra) { try $0.validate() }
        automaticClassification = decodeSnapshot(.automaticClassification, in: extra) { try $0.validate() }
        nativeMARSAlternative = decodeSnapshot(.nativeMARSAlternative, in: extra) { try $0.validate() }
        graphSummary = decodeSnapshot(.graphSummary, in: extra) { try $0.validate() }
        stratifiedTimeSeries = decodeSnapshot(.stratifiedTimeSeries, in: extra) { try $0.validate() }
        normalCapability = decodeSnapshot(.normalCapability, in: extra) { try $0.validate() }
        moodMedian = decodeSnapshot(.moodMedian, in: extra) { try $0.validate() }
        oneSample = decodeSnapshot(.oneSample, in: extra) { try $0.report.validate() }
        generalizedModel = decodeSnapshot(.generalizedModel, in: extra) { try $0.report.validate() }
        batchPrediction = decodeSnapshot(.batchPrediction, in: extra) {
            guard $0.report.inputs == $0.inputs else { throw WorkbookReading.archiveError }
            try $0.report.validate()
        }
        mixedPrediction = decodeSnapshot(.mixedPrediction, in: extra) { try $0.report.validate() }
        rankTest = decodeSnapshot(.rankTest, in: extra) { try $0.report.validate() }
        friedman = decodeSnapshot(.friedman, in: extra) { try $0.report.validate() }
        factorialAnalysis = decodeSnapshot(.factorialAnalysis, in: extra) { try $0.validate() }
        let hasBinarySurface = extra?.contains(.binaryResponseSurface) == true
        let hasBinaryScreening = extra?.contains(.binaryDefinitiveScreening) == true
        let binaryKey: ExtraKey = hasBinaryScreening ? .binaryDefinitiveScreening : .binaryResponseSurface
        let hasGrid = extra?.contains(.surfaceGrid) == true
        surfaceGrid = extra?.contains(.surfaceAnalysis) == true ? nil : decodeSnapshot(.surfaceGrid, in: extra) { try $0.report.validate() }
        surfaceAnalysis = hasGrid || extra?.contains(.automaticRegression) == true ? nil
            : decodeSnapshot(.surfaceAnalysis, in: extra) { try $0.report.validate() }
        let hasBinaryFactorial = extra?.contains(.binaryFactorial) == true
        binaryFactorial = hasBinarySurface || hasBinaryScreening ? nil : decodeSnapshot(.binaryFactorial, in: extra) { item in
            try item.report.validate()
            guard item.report.tabularFactorial != nil else { throw WorkbookReading.archiveError }
        }
        binaryDesign = hasBinaryFactorial || (hasBinarySurface && hasBinaryScreening) ? nil : decodeSnapshot(binaryKey, in: extra) { result in
            try result.validate()
            guard hasBinaryScreening ? result.isDefinitiveScreening : result.responseSurface == true
            else { throw WorkbookReading.archiveError }
        }
        oneWayANOVA = decodeSnapshot(.oneWayANOVA, in: extra) { try $0.validate() }
        responseOptimization = decodeSnapshot(.responseOptimization, in: extra) { try $0.validate() }
        predictiveOptimization = decodeSnapshot(.predictiveOptimization, in: extra) { try $0.validate() }
        predictiveModelDiagram = decodeSnapshot(.predictiveModelDiagram, in: extra) { try PredictiveModelDiagram.validate($0) }
    }

    private func decodeModelSnapshots(_ extra: SnapshotFields?) {
        mixedEffectsModel = decodeSnapshot(.mixedEffectsModel, in: extra) { try $0.validateStored() }
        cartClassification = decodeSnapshot(.cartClassification, in: extra) { try $0.validateClassification() }
        treeNetRegression = decodeSnapshot(.treeNetRegression, in: extra) { try $0.validate() }
        treeNetClassification = decodeSnapshot(.treeNetClassification, in: extra) { try $0.validate() }
        randomForestRegression = decodeSnapshot(.randomForestRegression, in: extra) { try RandomForestRegression.validate($0) }
        randomForestClassification = decodeSnapshot(.randomForestClassification, in: extra) { try $0.validate() }
        treeNetGraphs = decodeSnapshot(.treeNetGraphs, in: extra) { graphs in
            guard (1...TreeNetRegression.maximumGraphs).contains(graphs.count),
                  graphs.allSatisfy(\.isValid) else { throw WorkbookReading.archiveError }
        }
        individualPlotRows = decodeSnapshot(.individualPlotRows, in: extra) { figures in
            var remaining = WorkbookReading.maxCells
            for panels in figures.values {
                guard (1...32).contains(panels.count) else { throw WorkbookReading.archiveError }
                for panel in panels {
                    guard (1...2_048).contains(panel.count) else { throw WorkbookReading.archiveError }
                    for rows in panel.compactMap({ $0 }) {
                        guard rows.count <= remaining, rows.allSatisfy({ (1...WorkbookReading.maxCells).contains($0) }) else {
                            throw WorkbookReading.archiveError
                        }
                        remaining -= rows.count
                    }
                }
            }
        }
        multivariate = decodeSnapshot(.multivariate, in: extra) { try $0.report.validate() }
        reliability = decodeSnapshot(.reliability, in: extra) { try $0.validate() }
    }

    private func hasDamagedSnapshot(_ extra: SnapshotFields?) -> Bool {
        let hasBinarySurface = extra?.contains(.binaryResponseSurface) == true
        let hasBinaryScreening = extra?.contains(.binaryDefinitiveScreening) == true
        return extra?.contains(.fittedLine) == true && fittedLine == nil
            || extra?.contains(.attributeAgreement) == true && attributeAgreement == nil
            || extra?.contains(.gageLinearity) == true && gageLinearity == nil
            || extra?.contains(.typeOneGage) == true && typeOneGage == nil
            || extra?.contains(.emp) == true && emp == nil
            || extra?.contains(.adf) == true && adf == nil
            || extra?.contains(.boxCoxTimeSeries) == true && boxCoxTimeSeries == nil
            || extra?.contains(.attributeCapability) == true && attributeCapability == nil
            || extra?.contains(.nonparametricCapability) == true && nonparametricCapability == nil
            || extra?.contains(.nonnormalCapability) == true && nonnormalCapability == nil
            || extra?.contains(.johnson) == true && johnson == nil
            || extra?.contains(.distributionIdentification) == true && distributionIdentification == nil
            || extra?.contains(.automatedCapability) == true && automatedCapability == nil
            || extra?.contains(.attributeGage) == true && attributeGage == nil
            || extra?.contains(.expandedGage) == true && expandedGage == nil
            || extra?.contains(.toleranceIntervals) == true && toleranceIntervals == nil
            || extra?.contains(.acceptanceSampling) == true && acceptanceSampling == nil
            || extra?.contains(.variableAcceptanceSampling) == true && variableAcceptanceSampling == nil
            || extra?.contains(.acceptanceDecision) == true && acceptanceDecision == nil
            || extra?.contains(.gageRR) == true && gageRR == nil
            || extra?.contains(.gageRunChart) == true && gageRunChart == nil
            || extra?.contains(.trendAnalysis) == true && trendAnalysis == nil
            || extra?.contains(.seasonalDecomposition) == true && seasonalDecomposition == nil
            || extra?.contains(.doubleExponential) == true && doubleExponential == nil
            || extra?.contains(.kMeans) == true && kMeans == nil
            || extra?.contains(.correlations) == true && correlations == nil
            || extra?.contains(.movingAverage) == true && movingAverage == nil
            || extra?.contains(.singleExponential) == true && singleExponential == nil
            || extra?.contains(.holtWinters) == true && holtWinters == nil
            || extra?.contains(.arima) == true && arima == nil
            || extra?.contains(.marsRegression) == true && marsRegression == nil
            || extra?.contains(.automaticRegression) == true && automaticRegression == nil
            || extra?.contains(.automaticClassification) == true && automaticClassification == nil
            || extra?.contains(.nativeMARSAlternative) == true && nativeMARSAlternative == nil
            || extra?.contains(.graphSummary) == true && graphSummary == nil
            || extra?.contains(.stratifiedTimeSeries) == true && stratifiedTimeSeries == nil
            || extra?.contains(.normalCapability) == true && normalCapability == nil
            || extra?.contains(.moodMedian) == true && moodMedian == nil
            || extra?.contains(.oneSample) == true && oneSample == nil
            || extra?.contains(.generalizedModel) == true && generalizedModel == nil
            || extra?.contains(.batchPrediction) == true && batchPrediction == nil
            || extra?.contains(.mixedPrediction) == true && mixedPrediction == nil
            || extra?.contains(.rankTest) == true && rankTest == nil
            || extra?.contains(.friedman) == true && friedman == nil
            || extra?.contains(.factorialAnalysis) == true && factorialAnalysis == nil
            || extra?.contains(.surfaceGrid) == true && surfaceGrid == nil
            || extra?.contains(.surfaceAnalysis) == true && surfaceAnalysis == nil
            || extra?.contains(.binaryFactorial) == true && binaryFactorial == nil
            || (hasBinarySurface || hasBinaryScreening) && binaryDesign == nil
            || extra?.contains(.oneWayANOVA) == true && oneWayANOVA == nil
            || extra?.contains(.responseOptimization) == true && responseOptimization == nil
            || extra?.contains(.predictiveOptimization) == true && predictiveOptimization == nil
            || extra?.contains(.predictiveModelDiagram) == true && predictiveModelDiagram == nil
            || extra?.contains(.mixedEffectsModel) == true && mixedEffectsModel == nil
            || extra?.contains(.cartClassification) == true && cartClassification == nil
            || extra?.contains(.treeNetRegression) == true && treeNetRegression == nil
            || extra?.contains(.treeNetClassification) == true && treeNetClassification == nil
            || extra?.contains(.randomForestRegression) == true && randomForestRegression == nil
            || extra?.contains(.randomForestClassification) == true && randomForestClassification == nil
            || extra?.contains(.treeNetGraphs) == true && treeNetGraphs == nil
            || extra?.contains(.individualPlotRows) == true && individualPlotRows == nil
            || extra?.contains(.multivariate) == true && multivariate == nil
            || extra?.contains(.reliability) == true && reliability == nil
    }

    var assistantActions: Set<AssistantAction> {
        Outputs.reduce(into: []) { actions, node in node.collectActions(into: &actions) }
    }

    static func linkedGraph(_ uri: String, in command: String, source: Worksheet? = nil,
                            individualPlotRows: [String: MinitabProjectGraph.IndividualValuePlot.SourceRows] = [:],
                            readBlob: (String, Int) -> [Double]? = { _, _ in nil },
                            read: (String) -> Data?) -> MinitabProjectGraph? {
        let decoder = JSONDecoder()
        guard let key = try? WorkbookReading.archiveKey(uri + ".json"), key.hasPrefix(command + "/graphs/"),
              key.dropFirst(command.count).wholeMatch(of: #/\/graphs\/[0-9]+\/graph\.json/#) != nil,
              let bytes = read(key), let graph = try? decoder.decode(GraphDocument.self, from: bytes) else { return nil }
        var plot = MinitabProjectGraph(title: graph.Graph.Title ?? "")
        plot.reportCard = graph.Graph.FigureList?.compactMap(\.reportCard).first
        plot.detectionScale = graph.Graph.FigureList?.compactMap(\.detectionScale).first
        let embeddedProbabilityPlots = graph.Graph.FigureList?.flatMap(\.probabilityPlots).prefix(16) ?? []
        if !embeddedProbabilityPlots.isEmpty { plot.probabilityPlots = Array(embeddedProbabilityPlots) }
        if let groups = graph.Graph.FigureList, groups.count == 1, let group = groups.first {
            let path = String(key.dropLast(5))
            if graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.footnote).contains(where: {
                $0.contains("S/N ratio, Slope, S")
            }) == true, let signals = group.standaloneScatter?.signalTables {
                plot.tables = signals
            } else if let effects = group.factorEffects {
                plot.tables = effects
            } else if let series = group.connectedCategories, plot.effectPareto == nil {
                plot.timeSeries = series
            } else if var panels = group.standaloneScatter?.panelDependence(graphPath: path, graphsheetColumn: {
                graph.Graph.graphsheetColumn($0, graphPath: path)
            }) {
                panels.footnotes = graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.footnote)
                if panels.isValid { plot.xy = panels }
            } else if let residuals = group.residualGrid(graphPath: path) {
                plot.histograms = [residuals.histogram]
                plot.residualScatters = residuals.scatter
            } else if let residual = group.standaloneScatter?.standaloneResidual(graphsheetColumn: {
                graph.Graph.graphsheetColumn($0, graphPath: path)
            }) {
                plot.residualScatters = [residual]
            } else {
                plot.xy = group.predictiveScatter?.predictiveXY(source: source, readBlob: readBlob) {
                    graph.Graph.graphsheetColumn($0, graphPath: path)
                }
            }
        }
        if let groups = graph.Graph.FigureList, groups.count == 1, var effects = groups.first?.effectPareto {
            effects.subtitle = graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.subtitle).first
            plot.effectPareto = effects
        }
        var budget = WorkbookReading.maxCells
        let tables = graph.Graph.FigureList?.flatMap { $0.tables(budget: &budget) } ?? []
        if !tables.isEmpty { plot.tables = tables }
        struct LinkedScatter: Decodable { let Figure: MinitabResidualPlotDocument.Scatter }
        var marginalCandidate: MinitabProjectGraph.XY?
        var marginalTickLinks: [String?]? = nil
        var histogramTickKeys: [String] = []
        var histogramTicks: [String: [Double]] = [:]
        var scatterCount = 0
        var figures = Set<String>()
        for value in graph.figurePaths.prefix(16) {
            guard let reference = try? WorkbookReading.archiveKey(value), reference.hasPrefix(command + "/figures/"),
                  let link = reference.dropFirst(command.count)
                    .wholeMatch(of: #/(\/figures\/[0-9]+\/figure)\/Figure(?:\/.*)?/#) else { continue }
            let file = command + link.1 + ".json"
            guard figures.insert(file).inserted, let figure = read(file) else { continue }
            if graph.figurePaths.count == 1,
               let distribution = try? decoder.decode(MinitabDistributionPlotDocument.self, from: figure),
               let saved = distribution.plot(path: String(file.dropLast(5)),
                                              subtitles: graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.subtitle) ?? [],
                                              footnotes: graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.footnote) ?? []) {
                plot.distributionPlot = saved
            } else if graph.figurePaths.count == 1, plot.tables == nil,
                      let dots = try? decoder.decode(DotPlot.NativeDocument.self, from: figure),
                      let tables = dots.tables() {
                plot.tables = tables
            } else if graph.figurePaths.count == 1, plot.tables == nil,
                      let contour = try? decoder.decode(MinitabContourDocument.self, from: figure),
                      let tables = contour.tables() {
                plot.tables = tables
            } else if graph.figurePaths.count == 1, plot.tables == nil,
                      let spatial = try? decoder.decode(MinitabSpatialDocument.self, from: figure),
                      let tables = spatial.tables(source: source) {
                plot.tables = tables
            } else if graph.figurePaths.count == 1, plot.tables == nil,
                      let area = try? decoder.decode(MinitabAreaDocument.self, from: figure),
                      let table = area.table(source: source) {
                plot.tables = [table]
            } else if graph.figurePaths.count == 1, plot.tables == nil,
                      let pie = try? decoder.decode(MinitabPieDocument.self, from: figure),
                      let tables = pie.tables() {
                plot.tables = tables
            } else if let histogram = (try? decoder.decode(MinitabHistogramDocument.self, from: figure))?.Figure.histogram {
                if plot.histograms == nil { plot.histograms = [] }
                plot.histograms?.append(histogram)
                let key = "/" + String(file.dropLast(5)) + "/Figure/ScaleStates/0/AttrByModel/0/Value/TickPos/WorksheetVar/WorksheetVarBody"
                histogramTickKeys.append(key)
                if let scales = (try? decoder.decode(MinitabMarginalTickDocument.self, from: figure))?.Figure.ScaleStates,
                   scales.first?.CalcScaleType == 3, let values = scales.first?.tick?.WorksheetVar?.values {
                    histogramTicks[key] = values
                }
            } else if graph.figurePaths.count == 1, plot.tables == nil,
                      let scatter = try? decoder.decode(MinitabScatterDocument.self, from: figure),
                      let tables = scatter.tables(source: source) {
                plot.tables = tables
            } else if let scatter = (try? decoder.decode(LinkedScatter.self, from: figure))?.Figure,
                      let xy = scatter.marginalXY(source: source, readBlob: readBlob) {
                scatterCount += 1
                marginalCandidate = xy
                if let scales = (try? decoder.decode(MinitabMarginalTickDocument.self, from: figure))?.Figure.ScaleStates,
                   scales.count >= 2 {
                    marginalTickLinks = scales.prefix(2).map { $0.CalcScaleType == 2 ? $0.tick?.WorksheetVar?.reference : nil }
                }
            } else if let probability = (try? decoder.decode(MinitabProbabilityPlotDocument.self, from: figure))?.Figure.plot {
                if plot.probabilityPlots == nil { plot.probabilityPlots = [] }
                if (plot.probabilityPlots?.count ?? 0) < 16 { plot.probabilityPlots?.append(probability) }
            } else if graph.figurePaths.count == 1,
                      let ecdf = try? decoder.decode(MinitabEmpiricalCDFDocument.self, from: figure),
                      let tables = ecdf.tables(title: plot.title,
                                             subtitles: graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.subtitle) ?? [],
                                             footnotes: graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.footnote) ?? []) {
                plot.ecdfTables = tables
            } else if graph.figurePaths.count == 1, plot.effectPareto == nil,
                      let chart = try? decoder.decode(MinitabCategoryPlotDocument.LegacyBars.self, from: figure),
                      let preview = chart.preview {
                plot.bars = preview.bars
                plot.timeSeries = preview.line
            } else if let category = try? decoder.decode(MinitabCategoryPlotDocument.self, from: figure) {
                let path = String(file.dropLast(5))
                let parent = "/" + path + "/Figure/GraphModels/0"
                let intervals = graph.Graph.AnnotationSet?.intervals(parent: parent) ?? [:]
                if let series = category.timeSeries(path: path, command: command, read: read, sourceWorksheet: source,
                                                    subtitle: graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.subtitle).first,
                                                    footnotes: graph.Graph.AnnotationSet?.GraphElements?.compactMap(\.footnote) ?? []) {
                    plot.timeSeries = series
                } else if let boxplot = category.boxplot(path: path, intervals: intervals, source: source) {
                    if plot.boxplots == nil { plot.boxplots = [] }
                    plot.boxplots?.append(boxplot)
                } else if let individual = category.individualValuePlot(path: path,
                    reference: graph.Graph.AnnotationSet?.horizontalReference(parent: parent), source: source,
                    savedRows: individualPlotRows[file]) {
                    if plot.individualValuePlots == nil { plot.individualValuePlots = [] }
                    plot.individualValuePlots?.append(individual)
                }
            }
        }
        if graph.figurePaths.count == 3, figures.count == 3, scatterCount == 1,
           var xy = marginalCandidate, let histograms = plot.histograms, histograms.count == 2,
           histograms.allSatisfy({ histogram in
               guard histogram.panels.count == 1, histogram.panels[0].fit.isEmpty else { return false }
               var remaining = xy.series[0].points.count
               for bin in histogram.panels[0].bins {
                   guard bin.count <= remaining else { return false }
                   remaining -= bin.count
               }
               return remaining == 0
           }),
           histograms[0].xAxis == xy.xAxis, histograms[1].xAxis == xy.yAxis {
            if let links = marginalTickLinks, histogramTickKeys.count == 2 {
                for axis in 0..<2 where links[axis] == histogramTickKeys[axis] {
                    guard let values = histogramTicks[histogramTickKeys[axis]] else { continue }
                    var withTicks = xy
                    if axis == 0 { withTicks.xTicks = values } else { withTicks.yTicks = values }
                    if withTicks.isValid { xy = withTicks }
                }
            }
            let elements = graph.Graph.AnnotationSet?.GraphElements ?? []
            let subtitles = elements.compactMap(\.subtitle)
            let footnotes = elements.compactMap(\.footnote)
            guard subtitles.count <= 2048, footnotes.count <= 2048 else { return nil }
            if !subtitles.isEmpty { xy.subtitles = subtitles }
            if !footnotes.isEmpty { xy.footnotes = footnotes }
            plot.xy = xy
            plot.marginalHistogram = true
        }
        return plot
    }

    static func decode(_ data: Data, treeBudget: BoostingTreeArchive.Budget = .init()) throws -> Self {
        let decoder = JSONDecoder()
        decoder.userInfo[BoostingTreeArchive.budgetKey] = treeBudget
        if let result = try? decoder.decode(Self.self, from: data) { return result }
        guard let source = String(data: data, encoding: .utf8) else { throw WorkbookReading.archiveError }
        // Some Minitab chart settings emit non-JSON numbers. The original bytes are kept for export.
        let tokens = try NSRegularExpression(pattern: #""(?:[^"\\]++|\\.)*+"|(?:-?Infinity|NaN)(?=\s*[,}\]])"#)
        let repaired = NSMutableString(string: source)
        for match in tokens.matches(in: source, range: NSRange(location: 0, length: repaired.length)).reversed()
            where repaired.character(at: match.range.location) != 34 {
            repaired.replaceCharacters(in: match.range, with: "null")
        }
        return try decoder.decode(Self.self, from: Data((repaired as String).utf8))
    }

    func results(budget: inout Int, collectReportObjects: Bool = false, linkedGraph: (String) -> MinitabProjectGraph?)
        -> (tables: [MinitabProjectTable], graphs: [MinitabProjectGraph], text: [String],
            complete: Bool, recode: Bool, reportObjects: [ReportObject]) {
        var tables: [MinitabProjectTable] = []
        var graphs: [MinitabProjectGraph] = []
        var text: [String] = []
        var reportObjects: [ReportObject]? = collectReportObjects ? [] : nil
        var complete = (!Outputs.isEmpty || hasSnapshot) && !damagedSnapshot
        var recode = false
        // Preserve the single, fully rendered diagnostic, never a partial sentence or an unknown child.
        if complete, Outputs.count == 1, let node = Outputs.first, node.Visible == true,
           node.Outputs.isEmpty, node.GraphDoc == "", let data = node.Data,
           data.ClassId == 401, data.Severity == 3, data.SentenceValues?.isEmpty == true,
           let base = data.Base, !base.isEmpty, let errorText, errorText == "* ERROR * " + base {
            return ([], [], [errorText], true, false, [])
        }
        for node in Outputs {
            node.collect(section: nil, listSeparator: listSeparator, tables: &tables, graphs: &graphs, text: &text,
                         reportObjects: &reportObjects, complete: &complete,
                         recode: &recode, budget: &budget, linkedGraph: linkedGraph)
        }
        return (tables, graphs, text, complete, recode, reportObjects ?? [])
    }
}
