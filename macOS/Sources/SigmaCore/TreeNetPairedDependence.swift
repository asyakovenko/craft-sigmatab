import Foundation

extension TreeNetRegression {
    public static func pairedDependence(of report: AnalysisRun, xID: String, yID: String, in sheet: Worksheet,
                                        centered: Bool, styles: PairPlotStyle = .surface,
                                        cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        guard report.worksheetID == sheet.id, report.worksheetRevision == sheet.dataRevision,
              let x = report.treeNetPartialDependenceColumns.firstIndex(of: xID),
              let y = report.treeNetPartialDependenceColumns.firstIndex(of: yID) else {
            throw SigmaError.invalid("Для графика частичной зависимости нужны исходные данные сохранённой модели TreeNet.")
        }
        let series = report.treeNetDependenceSeries(centered: centered)
        let pairs = try series.map { series in
            try series.model.pairedDependence(x, y, in: sheet, centered: centered, styles: styles, responseAxis: series.axis,
                                              classLabel: series.classLabel, cancellation: cancellation)
        }
        let tables = pairs.flatMap(\.tables)
        guard !tables.isEmpty, let model = series.first?.model else {
            throw SigmaError.invalid("Для выбранной пары нет совместных наблюдений.")
        }
        var result = AnalysisRun(title: partialDependenceTitle, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [model.inputs[x].name, model.inputs[y].name], metrics: [])
        result.minitabSourceColumns = report.minitabSourceColumns
        result.minitabTables = tables
        let graphs = pairs.compactMap(\.graph)
        result.minitabGraphs = graphs.isEmpty ? nil : graphs
        return result
    }
}

extension TreeNetRegression.StoredModel {
    func dependenceOutputs(important: [Int], in sheet: Worksheet, options: TreeNetRegression.Options,
                           responseAxis: ((Bool) -> String)? = nil, classLabel: String? = nil,
                           cancellation: () throws -> Void) throws -> (tables: [MinitabProjectTable], graphs: [MinitabProjectGraph]) {
        var graphs = try important.prefix(options.partialDependenceCount).compactMap { index in
            try partialDependence(predictorIndex: index, in: sheet, centered: options.centersPartialDependence,
                                  responseAxis: responseAxis?(options.centersPartialDependence), classLabel: classLabel,
                                  cancellation: cancellation)
        }
        var tables: [MinitabProjectTable] = []
        var remainingPairs = options.pairedDependenceCount
        for row in important.indices.dropFirst() where remainingPairs > 0 {
            for col in 0..<row {
                let pair = try pairedDependence(important[row], important[col], in: sheet,
                                                centered: options.centersPairedDependence, styles: options.pairPlotStyles,
                                                responseAxis: responseAxis?(options.centersPairedDependence), classLabel: classLabel,
                                                cancellation: cancellation)
                tables += pair.tables
                if let graph = pair.graph { graphs.append(graph) }
                remainingPairs -= 1
                if remainingPairs == 0 { break }
            }
        }
        return (tables, graphs)
    }

    private struct Pair: Hashable {
        let x: Cell
        let y: Cell

        static func ordered(_ lhs: Pair, _ rhs: Pair) -> Bool {
            func compare(_ a: Cell, _ b: Cell) -> Bool {
                if let x = a.number, let y = b.number { return x < y }
                return a.text < b.text
            }
            return lhs.x == rhs.x ? compare(lhs.y, rhs.y) : compare(lhs.x, rhs.x)
        }
    }

    func pairedDependence(_ x: Int, _ y: Int, in sheet: Worksheet, centered: Bool, styles: TreeNetRegression.PairPlotStyle,
                          responseAxis: String? = nil, classLabel: String? = nil,
                          cancellation: () throws -> Void) throws -> (tables: [MinitabProjectTable], graph: MinitabProjectGraph?) {
        guard x != y, inputs.indices.contains(x), inputs.indices.contains(y), let training = partialDependenceTraining,
              let xColumn = sheet.columns.first(where: { $0.id == training.predictorIDs[x] }),
              let yColumn = sheet.columns.first(where: { $0.id == training.predictorIDs[y] }),
              xColumn.kind == inputs[x].kind, yColumn.kind == inputs[y].kind,
              let last = training.rows.last, last < sheet.rowCount else {
            throw SigmaError.invalid("Выберите два разных предиктора на исходном листе модели TreeNet.")
        }
        var masses: [Pair: Double] = [:]
        for (position, row) in training.rows.enumerated() {
            if position.isMultiple(of: 4096) { try cancellation() }
            guard xColumn.values.indices.contains(row), yColumn.values.indices.contains(row) else { continue }
            let key = Pair(x: xColumn.values[row], y: yColumn.values[row])
            guard key.x != .missing, key.y != .missing,
                  key.x.number?.isFinite != false, key.y.number?.isFinite != false else { continue }
            masses[key, default: 0] += training.weights[position]
        }
        guard !masses.isEmpty else { return ([], nil) }
        guard masses.count <= WorkbookReading.maxCells / 3 else { throw Statistics.rangeError }

        let pairs = masses.keys.sorted(by: Pair.ordered)
        let estimates = try pairs.map { pair in
            try marginalFit(x, at: pair.x, second: (y, pair.y), cancellation: cancellation)
        }
        var average = 0.0, totalMass = 0.0
        if centered {
            for (pair, value) in zip(pairs, estimates) {
                let mass = masses[pair]!
                totalMass += mass
                average += (value - average) * (mass / totalMass)
            }
        }
        let fits = estimates.map { $0 - average }
        guard fits.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let axis = responseAxis ?? (centered ? "Центрированный прогноз" : "Прогноз")
        let classTitle = classLabel.map { " · Класс \($0)" } ?? ""
        let title = "\(xColumn.name) · \(yColumn.name)\(classTitle)"
        let observed = MinitabProjectTable(section: "TreeNet · Пары предикторов", title: title,
                                          headers: [xColumn.name, yColumn.name, axis],
                                          rows: zip(pairs, fits).map { [$0.0.x, $0.0.y, .number($0.1)] })

        if inputs[x].categorical || inputs[y].categorical {
            let swapsAxes = !inputs[y].categorical
            let points = zip(pairs, fits).map { pair, fit in
                MinitabProjectGraph.PairedDependence.Point(x: swapsAxes ? pair.y : pair.x,
                                                          level: swapsAxes ? pair.x : pair.y, fit: fit)
            }
            var graph = MinitabProjectGraph(title: "Частичная зависимость TreeNet · \(title)")
            graph.pairedDependence = .init(xAxis: swapsAxes ? yColumn.name : xColumn.name,
                                          levelAxis: swapsAxes ? xColumn.name : yColumn.name,
                                          responseAxis: axis, categoricalX: inputs[x].categorical && inputs[y].categorical,
                                          centered: centered, points: points)
            guard graph.isValid else { throw Statistics.rangeError }
            return ([observed], graph)
        }

        let samples: [ContourPlot.Sample] = try zip(pairs, fits).enumerated().map { index, item in
            guard let x = item.0.x.number, let y = item.0.y.number else { throw Statistics.rangeError }
            return .init(row: index + 1, x: x, y: y, z: item.1)
        }
        // A surface has no area when the observed predictor pairs occupy one axis level.
        guard samples.count >= 3, Set(samples.map(\.x)).count > 1, Set(samples.map(\.y)).count > 1 else {
            return ([observed], nil)
        }
        var contour = ContourPlot.Settings()
        contour.modelPanel = false
        contour.title = "Частичная зависимость · \(title)"
        let mesh = try ContourPlot.fit(samples: samples, settings: contour, cancellation: cancellation)
        var tables: [MinitabProjectTable] = []
        if styles.contains(.surface) {
            var surface = ScatterPlot3D.Settings()
            surface.surfacePlot = true
            surface.surfaceStyle = .init()
            surface.symbols = false
            surface.modelPanel = false
            surface.title = contour.title
            tables += try ScatterPlot3D.fitted(response: axis, x: xColumn, y: yColumn, mesh: mesh,
                                                probability: false, settings: surface).tables()
        }
        if styles.contains(.contour) {
            tables += try ContourPlot.fitted(response: axis, x: xColumn, y: yColumn, mesh: mesh,
                                             probability: false, settings: contour).tables()
        }
        return (tables + [observed], nil)
    }
}
