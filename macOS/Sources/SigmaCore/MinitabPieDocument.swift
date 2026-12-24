import Foundation

struct MinitabPieDocument: Decodable {
    private struct FigureData: Decodable {
        struct Model: Decodable {
            let ClassId: Int
            let ShowData: Bool
            let CategoryCol, CountCol: MinitabHistogramDocument.FigureData.Column
        }
        struct State: Decodable {
            struct Option: Decodable { let Value: Double }
            struct Labels: Decodable { let Category, Frequency, Percent: Option }
            let StartAngle, PieDiameter, DisplayType: Option
            let SliceLabel: Labels
        }
        struct Legend: Decodable { let Show: Bool }
        struct Panel: Decodable { let GraphModels: [Int] }
        let ClassId: Int
        let GraphModels: [Model]
        let FigureState: State
        let DataRepList: [MinitabContourDocument.Layer]
        let Legends: [Legend]
        let Panels: [Panel]
    }
    private let Figure: FigureData

    func tables() -> [MinitabProjectTable]? {
        let state = Figure.FigureState
        guard Figure.ClassId == 276, state.DisplayType.Value == 0,
              Figure.Panels.count == 1, Figure.Panels[0].GraphModels == [0],
              Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == 7,
              layer.DataReps.filter(\.Value.Show).map(\.Key) == [57],
              Figure.GraphModels.count == 1, let model = Figure.GraphModels.first,
              model.ClassId == 277, model.ShowData,
              let names = model.CategoryCol.values.TextData, let counts = model.CountCol.values.NumericData,
              names.count == counts.count, (1...WorkbookReading.maxCells / 6).contains(names.count),
              Set(names).count == names.count, names.allSatisfy({ !$0.isEmpty }),
              counts.allSatisfy({ $0.isFinite && $0 > 0 && $0 != WorkbookReading.minitabMissingNumber })
        else { return nil }
        // These columns already contain the saved slices, including any combined categories.
        let categories = Column(id: "category", name: "", kind: .text, values: names.map(Cell.text))
        let summary = Column(id: "count", name: "", kind: .numeric, values: counts.map(Cell.number))
        var options = PieChart.Options()
        options.angle = state.StartAngle.Value
        options.diameter = state.PieDiameter.Value
        options.legend = Figure.Legends.contains(where: \.Show)
        if state.SliceLabel.Category.Value == 1 { options.labels.insert(.category) }
        if state.SliceLabel.Frequency.Value == 1 { options.labels.insert(.amount) }
        if state.SliceLabel.Percent.Value == 1 { options.labels.insert(.percent) }
        return try? PieChart.tables(categories: categories, summary: summary, grouping: [], frequency: nil,
                                    includedRows: nil, exclude: false, options: options, cancellation: {})
    }
}
