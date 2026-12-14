import Foundation

enum CategoryPlots {
    enum Kind {
        case boxplot, individual, dot

        var title: String {
            switch self {
            case .boxplot: "Диаграмма размаха"
            case .individual: "График отдельных значений"
            case .dot: "Точечная диаграмма"
            }
        }
    }

    enum Layout { case separate, panels, overlay }

    struct Options {
        var layout = Layout.separate
        var splitBy = false
        var sameY = false
        var omitMissing = false
        var panelLayout = MinitabProjectGraph.IndividualValuePlot.PanelLayout()
        var jitter: MinitabProjectGraph.IndividualValuePlot.Jitter?
        var mean = false
        var connectMeans = false
        var title: String?
        var categoryAxis: String?
        var valueAxis: String?
        var dot = DotPlot.Options()
        var dotVariablesLast = false
        var filterRows: Set<Int>?
        var excludeRows = false
    }

    private struct Key: Hashable {
        let response: String?
        let by: [Cell]
    }

    private struct Sample {
        let response: Column
        let by: [Cell]
        let factorValues: [Cell]
        let factorLabel: String
        let observations: [Double]
        let observationRows: [Int]
    }

    static func report(_ kind: Kind, responses: [Column], factors: [Column], by: [Column], frequencies: [Column], options: Options,
                       source: Worksheet, command: [String], cancellation: () throws -> Void) throws -> AnalysisRun {
        let grouping = by + factors
        let orders = grouping.map {
            Dictionary(($0.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        }
        func precedes(_ a: [Cell], _ b: [Cell]) -> Bool {
            guard let i = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
            if a[i] == .missing || b[i] == .missing { return a[i] != .missing }
            let left = orders[i][a[i]] ?? Int.max, right = orders[i][b[i]] ?? Int.max
            return left == right ? Cell.levelPrecedes(a[i], b[i]) : left < right
        }
        func label(_ values: [Cell], _ columns: [Column]) -> String {
            zip(columns, values).map { $1 == .missing ? "*" : $0.displayText(for: $1) }.joined(separator: " · ")
        }
        func tracksRows(observations: Int, adding count: Int) -> Bool {
            kind == .individual || (kind == .dot && observations <= DotPlot.markerLimit - count)
        }
        var weightedCount = 0
        let samples = try responses.enumerated().flatMap { index, response -> [Sample] in
            let frequency = frequencies.count <= 1 ? frequencies.first : frequencies[index]
            var groups: [[Cell]: [Double]] = [:]
            var observationRows: [[Cell]: [Int]] = [:]
            for (i, cell) in response.values.enumerated() {
                if i.isMultiple(of: 1024) { try cancellation() }
                if let rows = options.filterRows, rows.contains(i + 1) == options.excludeRows { continue }
                guard let value = cell.number else { continue }
                let levels = grouping.map { column -> Cell in
                    guard column.values.indices.contains(i), column.values[i] != .text("") else { return .missing }
                    return column.values[i]
                }
                if options.omitMissing, levels.contains(.missing) { continue }
                if let frequency {
                    guard frequency.values.indices.contains(i), let number = frequency.values[i].number else { continue }
                    guard let weight = Int(exactly: number), weight >= 0 else {
                        throw SigmaError.invalid("Частоты должны быть неотрицательными целыми числами.")
                    }
                    if weight == 0 { continue }
                    guard weight <= WorkbookReading.maxCells - weightedCount else {
                        throw SigmaError.invalid("Сумма частот превышает лимит наблюдений проекта.")
                    }
                    weightedCount += weight
                    if tracksRows(observations: groups[levels]?.count ?? 0, adding: weight) {
                        observationRows[levels, default: []].append(contentsOf: repeatElement(i + 1, count: weight))
                    }
                    groups[levels, default: []].append(contentsOf: repeatElement(value, count: weight))
                } else {
                    if kind == .dot {
                        guard weightedCount < WorkbookReading.maxCells else { throw Statistics.rangeError }
                        weightedCount += 1
                    }
                    if tracksRows(observations: groups[levels]?.count ?? 0, adding: 1) {
                        observationRows[levels, default: []].append(i + 1)
                    }
                    groups[levels, default: []].append(value)
                }
            }
            guard !groups.isEmpty else { throw SigmaError.invalid("В столбце «\(response.name)» нет наблюдений для графика.") }
            return groups.keys.sorted(by: precedes).map { levels in
                Sample(response: response, by: Array(levels.prefix(by.count)),
                       factorValues: Array(levels.dropFirst(by.count)),
                       factorLabel: label(Array(levels.dropFirst(by.count)), factors), observations: groups[levels]!,
                       observationRows: observationRows[levels] ?? [])
            }
        }
        let range: ClosedRange<Double>?
        if options.sameY && kind != .dot {
            guard let low = samples.compactMap({ $0.observations.min() }).min(),
                  let high = samples.compactMap({ $0.observations.max() }).max(), (high - low).isFinite else {
                throw Statistics.rangeError
            }
            range = low...high
        } else {
            range = nil
        }
        func dateFormat(_ column: Column) -> Column.DateDisplay? {
            column.kind == .dateSerial ? column.dateDisplay ?? .dateTime : nil
        }
        func clockUnit(_ column: Column) -> Int {
            guard let display = dateFormat(column) else { return 0 }
            let format = column.importedDateFormat ?? MinitabWorksheetWriting.dateFormat(display)
            return Int(WorksheetDates.formatUnits(format.modern)?.max() ?? 13)
        }
        let graphKeys = samples.map {
            Key(response: options.layout == .separate ? $0.response.id : nil, by: options.splitBy ? $0.by : [])
        }
        let groupsByGraph = Dictionary(grouping: samples.indices, by: { graphKeys[$0] })
        func panelKey(_ index: Int) -> Key {
            Key(response: options.layout == .panels ? samples[index].response.id : nil,
                by: options.splitBy ? [] : samples[index].by)
        }
        func intervalLimit(_ panels: Int) -> Int {
            let columns = options.panelLayout.columns ?? Int(ceil(sqrt(Double(panels))))
            // Standard landscape figure. The grouped reference graph uses two thirds of its width.
            let widthLimit = factors.isEmpty ? 75.0 : 50.0
            return max(1, Int((widthLimit / Double(max(1, columns))).rounded()))
        }
        var sharedDotEdges: [Double]?
        if kind == .dot && options.sameY {
            let mostPanels = groupsByGraph.values.map { Set($0.map(panelKey)).count }.max() ?? 1
            let sharedDate = responses.compactMap(dateFormat).first.map { display in
                responses.allSatisfy { dateFormat($0) == display } ? display : .dateTime
            }
            sharedDotEdges = try DotPlot.boundaries(samples.flatMap(\.observations), binning: options.dot.bins,
                                                     intervalLimit: intervalLimit(mostPanels), dateAxis: sharedDate,
                                                     clockUnit: responses.map(clockUnit).max() ?? 13)
        }
        var seenGraphs = Set<Key>()
        var graphs: [MinitabProjectGraph] = [], tables: [MinitabProjectTable] = []
        for key in graphKeys where seenGraphs.insert(key).inserted {
            guard let indices = groupsByGraph[key], let first = indices.first else { continue }
            let response = samples[first].response
            let date = dateFormat(response)
            guard indices.allSatisfy({ dateFormat(samples[$0].response) == date }) else {
                throw SigmaError.invalid("Для общего графика выберите числовые столбцы или столбцы дат с одинаковым форматом.")
            }
            let multiple = Set(indices.map { samples[$0].response.id }).count > 1
            let hasModelPanels = options.layout == .panels && multiple
            let panelKeys = indices.map(panelKey)
            let groupsByPanel = Dictionary(grouping: panelKeys.indices, by: { panelKeys[$0] })
            var seenPanels = Set<Key>()
            var boxPanels: [MinitabProjectGraph.Boxplot.Panel] = []
            var individualPanels: [MinitabProjectGraph.IndividualValuePlot.Panel] = []
            var rows: [[Cell]] = []
            func display(_ value: Double) -> Cell {
                if let date, let text = WorksheetDates.format(value, as: date) { return .text(text) }
                return .number(value)
            }
            var orderedPanels = panelKeys.filter { seenPanels.insert($0).inserted }
            if options.panelLayout.variablesFirst == false {
                orderedPanels.sort { precedes($0.by, $1.by) }
            }
            guard options.panelLayout.isValid(for: orderedPanels.count) else {
                throw SigmaError.invalid("Выбранная сетка не вмещает все панели.")
            }
            let layout = options.panelLayout == .init() ? nil : options.panelLayout
            let category = options.categoryAxis ?? (factors.isEmpty ? "Переменная" : factors.map(\.name).joined(separator: " · "))
            let value = options.valueAxis ?? (multiple ? "Значение" : response.name)
            if kind == .dot {
                let edges = try sharedDotEdges ?? DotPlot.boundaries(indices.flatMap { samples[$0].observations },
                                                                     binning: options.dot.bins, intervalLimit: intervalLimit(orderedPanels.count),
                                                                     dateAxis: date, clockUnit: clockUnit(response))
                var grid = options.panelLayout
                let columns = grid.columns ?? Int(ceil(sqrt(Double(orderedPanels.count))))
                grid.columns = columns
                grid.rows = grid.rows ?? (orderedPanels.count + columns - 1) / columns
                let showGrid = (orderedPanels.count > 1 || layout != nil) && grid.isValid(for: orderedPanels.count)
                var dotOptions = options.dot
                dotOptions.explicitTitle = options.title?.isEmpty == false
                for (panelIndex, panel) in orderedPanels.enumerated() {
                    guard let positions = groupsByPanel[panel], let first = positions.first else { continue }
                    let orderedPositions = options.dotVariablesLast ? positions.sorted { left, right in
                        let a = samples[indices[left]], b = samples[indices[right]]
                        if a.factorValues == b.factorValues { return left < right }
                        return precedes(a.by + a.factorValues, b.by + b.factorValues)
                    } : positions
                    let panelTitle = [options.title ?? (hasModelPanels ? samples[indices[first]].response.name : value),
                                      label(options.splitBy ? key.by : panel.by, by)]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    let groups = orderedPositions.map { index in
                        let sample = samples[indices[index]]
                        let name = sample.factorLabel.isEmpty ? sample.response.name
                            : (options.dotVariablesLast ? sample.factorLabel + " · " + sample.response.name
                               : (options.layout == .overlay && multiple ? sample.response.name + " · " + sample.factorLabel : sample.factorLabel))
                        return (label: name, values: sample.observations)
                    }
                    tables.append(try DotPlot.table(title: panelTitle, axis: value, category: category, date: date,
                                                    groups: groups, edges: edges, options: dotOptions, panelIndex: panelIndex,
                                                    panelLayout: showGrid ? grid : nil,
                                                    observationRows: orderedPositions.map { samples[indices[$0]].observationRows },
                                                    cancellation: cancellation))
                }
                continue
            }
            for panel in orderedPanels {
                try cancellation()
                guard let positions = groupsByPanel[panel], let start = positions.first else { continue }
                let panelName = [hasModelPanels ? samples[indices[start]].response.name : "", label(panel.by, by)]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                var boxes: [MinitabProjectGraph.Boxplot.Group] = []
                var individuals: [MinitabProjectGraph.IndividualValuePlot.Group] = []
                for i in positions {
                    let sample = samples[indices[i]]
                    let values = sample.observations
                    let series = sample.response.name
                    let group = sample.factorLabel.isEmpty ? series
                        : (options.layout == .overlay && multiple ? series + " · " + sample.factorLabel : sample.factorLabel)
                    let mean = try Statistics.center(values)
                    let visibleMean = options.mean || options.connectMeans ? mean : nil
                    let identity: [Cell] = [panelName.isEmpty ? .missing : .text(panelName), .text(group), .number(Double(values.count)), display(mean)]
                    if kind == .boxplot {
                        guard let box = BoxPlotSummary.fit(values, whiskersAtObservations: true), box.isValid else {
                            throw Statistics.rangeError
                        }
                        boxes.append(.init(label: group, count: values.count, summary: box, mean: visibleMean, observations: values))
                        rows.append(identity + [display(box.lowerQuartile), display(box.median), display(box.upperQuartile),
                                                display(box.low), display(box.high), .number(Double(box.outliers.count))])
                    } else {
                        individuals.append(.init(label: group, values: values, mean: visibleMean,
                                                 sourceRows: sample.observationRows))
                        rows.append(identity)
                    }
                }
                if kind == .boxplot {
                    boxPanels.append(.init(label: panelName, groups: boxes))
                } else {
                    individualPanels.append(.init(label: panelName, groups: individuals))
                }
            }
            let graphTitle = options.title ?? [kind.title, multiple ? "" : response.name, label(key.by, by)]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            let showMean = options.mean ? true : nil
            let connect = options.connectMeans ? true : nil
            var graph = MinitabProjectGraph(title: graphTitle)
            var headers = ["Панель", "Группа", "N", "Среднее"]
            if kind == .boxplot {
                graph.boxplots = [.init(categoryAxis: category, valueAxis: value, panels: boxPanels,
                                        showsMeanSymbols: showMean, connectsMeans: connect, valueRange: range, valueDateDisplay: date, panelLayout: layout)]
                headers += ["Q1", "Медиана", "Q3", "Нижний ус", "Верхний ус", "Выбросы"]
            } else {
                graph.individualValuePlots = [.init(categoryAxis: category, valueAxis: value, panels: individualPanels,
                                                    showsMeanSymbols: showMean, connectsMeans: connect,
                                                    jitter: options.jitter, valueDateDisplay: date, valueRange: range, panelLayout: layout)]
            }
            guard graph.isValid else { throw SigmaError.invalid("Слишком много групп или слишком широкий диапазон значений графика.") }
            graphs.append(graph)
            tables.append(.init(section: graphTitle, title: "Сводка по группам", headers: headers, rows: rows))
        }
        var run = AnalysisRun(title: kind.title, worksheet: source.name, worksheetID: source.id,
                              worksheetRevision: source.dataRevision, inputs: responses.map(\.name), parameters: [], metrics: [])
        if !graphs.isEmpty { run.minitabGraphs = graphs }
        run.minitabTables = tables
        run.minitabSourceColumns = (responses + grouping + frequencies).map(\.id)
        run.minitabCommandLines = command
        return run
    }
}
