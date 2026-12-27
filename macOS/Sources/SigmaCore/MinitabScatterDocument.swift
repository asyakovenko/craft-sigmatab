import Foundation

struct MinitabPlotColumnLink: Decodable {
    struct Variable: Decodable { let WorksheetVarBody: String }
    let WorksheetVar: Variable

    func column(in sheet: Worksheet) -> Column? {
        Self.column(body: WorksheetVar.WorksheetVarBody, in: sheet)
    }

    static func column(body: String, in sheet: Worksheet) -> Column? {
        let suffix = "/WorksheetVarBody"
        guard body.hasSuffix(suffix) else { return nil }
        return column(path: String(body.dropLast(suffix.count)), in: sheet)
    }

    static func column(path: String, in sheet: Worksheet) -> Column? {
        // MPX offsets refer to the original order. A reused C-number is not the deleted column.
        guard let identity = sheet.minitabIdentity, let uri = identity.uri,
              let target = path.wholeMatch(of: #/(\/sheets\/[0-9]+\/sheet)\/Data\/Columns\/([0-9]+)/#),
              target.1 == uri, let index = Int(target.2), identity.columnOrder.indices.contains(index) else { return nil }
        let id = identity.columnOrder[index]
        guard identity.deletedColumns?[id] == nil else { return nil }
        return sheet.columns.first { $0.id == id }
    }
}

struct MinitabPlotFrame: Decodable {
    struct Scale: Decodable {
        struct Bounds: Decodable { let AdjScaleMin, AdjScaleMax: Double }
        let CalcScale: Bounds
    }
    struct Grid: Decodable { let Show: Bool; let MajorTickPositions: [Double] }
    let XScale, YScale: Scale
    let XGridLine, YGridLine: Grid
}

struct MinitabScatterDocument: Decodable {
    private struct Model: Decodable {
        let ClassId: Int
        let ShowData, XIsSecondary, YIsSecondary: Bool
        let XCol, YCol: MinitabPlotColumnLink
        let Rows, FilterRows: MinitabCategoryPlotDocument.RowSelection
    }
    private struct FigureData: Decodable {
        struct Panel: Decodable {
            let Index: Int
            let GraphModels: [Int]
            let Frame: MinitabPlotFrame?
        }
        struct State: Decodable {
            struct Placement: Decodable { let Value: Int }
            let MatrLabelPlacement: Placement?
            let BubbleSize: MinitabPlotColumnLink?
        }
        let ClassId: Int
        let FigureState: State
        let Panels: [Panel]
        let GraphModels: [Model]
        let DataRepList: [MinitabContourDocument.Layer]
    }
    private let Figure: FigureData

    func tables(source: Worksheet?) -> [MinitabProjectTable]? {
        let models = Figure.GraphModels
        guard let source, let model = models.first, models.count == Figure.Panels.count,
              models.count <= 400, Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first,
              models.indices.allSatisfy({ i in
                  let panel = Figure.Panels[i]
                  return panel.Index == i && panel.GraphModels == [i] && models[i].FilterRows.UseAllRows
                      && !models[i].XIsSecondary && !models[i].YIsSecondary
              }) else { return nil }
        let marks = layer.DataReps.filter(\.Value.Show).map(\.Key)
        if Figure.ClassId == 253, layer.GraphType == 5, marks == [32] {
            return matrix(in: source)
        }
        guard models.count == 1, model.ShowData,
              let x = model.XCol.column(in: source), let y = model.YCol.column(in: source) else { return nil }
        let count = x.dataRowCount
        guard count == y.dataRowCount, count <= WorkbookReading.maxCells / 7,
              let rows = model.Rows.worksheetIndices(in: count), !rows.isEmpty else { return nil }
        if model.Rows.UseAllRows, rows.count < count {
            // Minitab omits the bitmap when the complete pairs are a contiguous prefix.
            guard Figure.ClassId == 279, x.values.count >= count, y.values.count >= count,
                  (0..<count).allSatisfy({ i in
                      (x.values[i].number != nil && y.values[i].number != nil) == (i < rows.count)
                  }) else { return nil }
        }
        guard let frame = Figure.Panels.first?.Frame else { return nil }
        var options = MarginalPlot.Options()
        options.xMinimum = frame.XScale.CalcScale.AdjScaleMin
        options.xMaximum = frame.XScale.CalcScale.AdjScaleMax
        options.yMinimum = frame.YScale.CalcScale.AdjScaleMin
        options.yMaximum = frame.YScale.CalcScale.AdjScaleMax
        options.xTicks = frame.XGridLine.MajorTickPositions
        options.yTicks = frame.YGridLine.MajorTickPositions
        options.xGrid = frame.XGridLine.Show
        options.yGrid = frame.YGridLine.Show
        options.margins = .none
        let selected = Set(rows.map { $0 + 1 })
        switch (Figure.ClassId, model.ClassId, layer.GraphType) {
        case (279, 280, 1) where marks == [32]:
            return try? MarginalPlot.tables(x: x, y: y, frequency: nil, selectedRows: selected, exclude: false,
                                            options: options, cancellation: {})
        case (1322, 1323, 77) where marks == [69]:
            var bubble = BubblePlot.Options()
            bubble.x.minimum = options.xMinimum
            bubble.x.maximum = options.xMaximum
            bubble.y.minimum = options.yMinimum
            bubble.y.maximum = options.yMaximum
            guard let size = Figure.FigureState.BubbleSize?.column(in: source),
                  let result = try? BubblePlot.tables(x: x, y: y, size: size, selection: (false, selected),
                                                       scatter: options, options: bubble, cancellation: {}),
                  BubblePlot.panels(in: result).first?.plot.points.count == rows.count else { return nil }
            return result
        default: return nil
        }
    }

    private func matrix(in source: Worksheet) -> [MinitabProjectTable]? {
        let models = Figure.GraphModels
        let side = Int(Double(models.count).squareRoot())
        guard (2...20).contains(side), side * side == models.count,
              Figure.FigureState.MatrLabelPlacement?.Value == 1 else { return nil }
        let columns = models.prefix(side).compactMap { $0.XCol.column(in: source) }
        guard columns.count == side, let count = columns.first?.dataRowCount, count > 0,
              count <= WorkbookReading.maxCells / models.count,
              columns.allSatisfy({ $0.kind == .numeric && $0.dataRowCount == count && $0.values.count >= count })
        else { return nil }
        // A shared matrix is accurate only when each panel selects exactly its complete pairs.
        for (index, model) in models.enumerated() {
            let i = index % side, j = index / side
            let x = columns[i], y = columns[j]
            guard model.ClassId == 254, model.ShowData == (i != j),
                  model.XCol.column(in: source)?.id == x.id, model.YCol.column(in: source)?.id == y.id,
                  let rows = model.Rows.indices(in: count, allowingAllRows: true),
                  rows == (0..<count).filter({ x.values[$0].number != nil && y.values[$0].number != nil })
            else { return nil }
        }
        return CorrelationMatrixPlot.tables(columns: columns, layout: .FULL, annotation: .NOSTATS, boundaryLabels: false)
    }
}
