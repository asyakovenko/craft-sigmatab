import Foundation

extension MinitabProjectGraph {
    public struct EffectPareto: Codable, Equatable, Sendable {
        public struct Term: Codable, Equatable, Sendable {
            public let name: String
            public let value: Double
        }

        public let terms: [Term]
        public let termAxis: String
        public let effectAxis: String
        public let threshold: Double
        public internal(set) var subtitle: String?

        var isValid: Bool {
            (1...2_048).contains(terms.count) && Set(terms.map(\.name)).count == terms.count
                && !termAxis.isEmpty && !effectAxis.isEmpty
                && threshold.isFinite && threshold > 0 && threshold != WorkbookReading.minitabMissingNumber
                && terms.allSatisfy { !$0.name.isEmpty && $0.value.isFinite && $0.value >= 0 && $0.value != WorkbookReading.minitabMissingNumber }
                && zip(terms, terms.dropFirst()).allSatisfy { $0.value >= $1.value }
        }
    }
}

struct MinitabEffectParetoDocument: Decodable {
    private typealias Column = MinitabHistogramDocument.FigureData.Column

    private struct Model: Decodable {
        struct Input: Decodable { let WorksheetVar: Column }
        struct RowSelection: Decodable { let UseAllRows: Bool; let RowCt: Int }
        let ClassId: Int
        let XCol: Input
        let YCol: Input
        let Rows: RowSelection
        let ShowData: Bool
        let XIsSecondary: Bool
        let YIsSecondary: Bool
    }

    private struct State: Decodable {
        struct Choice: Decodable { let Value: Int }
        let CategoryOrder: Choice
        let FirstOnBottom: Bool
        let StackedData: Bool
    }

    private struct Panel: Decodable {
        struct PlotFrame: Decodable {
            struct Reference: Decodable {
                struct State: Decodable {
                    struct Position: Decodable { let Numeric: Bool; let Value: Double }
                    let ClassId: Int
                    let ReferencePos: Position
                }
                let Show: Bool
                let Active: Bool
                let ReferenceState: State
            }
            let YReference: [Reference]
        }
        let Frame: PlotFrame
    }

    private struct Layer: Decodable {
        struct Representation: Decodable {
            struct Style: Decodable { let Show: Bool }
            let Key: Int
            let Value: Style
        }
        let GraphType: Int
        let DataReps: [Representation]
    }

    private let ClassId: Int
    private let ReverseXWhenVertical: Bool
    private let ReverseYWhenVertical: Bool
    private let GraphModels: [Model]
    private let AxisLabelStates: [MinitabHistogramDocument.FigureData.AxisLabelState]
    private let FigureState: State
    private let Panels: [Panel]
    private let DataRepList: [Layer]

    var chart: MinitabProjectGraph.EffectPareto? {
        guard ClassId == 208, ReverseXWhenVertical, !ReverseYWhenVertical, FigureState.CategoryOrder.Value == 3,
              FigureState.FirstOnBottom, !FigureState.StackedData,
              GraphModels.count == 1, let model = GraphModels.first, model.ClassId == 209,
              model.ShowData, !model.XIsSecondary, !model.YIsSecondary, model.Rows.UseAllRows,
              DataRepList.count == 1, let layer = DataRepList.first, layer.GraphType == 4,
              layer.DataReps.filter(\.Value.Show).map(\.Key) == [4],
              Panels.count == 1, let panel = Panels.first,
              let names = model.XCol.WorksheetVar.values.TextData, let values = model.YCol.WorksheetVar.values.NumericData,
              (1...2_048).contains(names.count), values.count == names.count, model.Rows.RowCt == names.count,
              let termAxis = model.XCol.WorksheetVar.WorksheetVarBody.name, AxisLabelStates.count == 2 else { return nil }
        let references = panel.Frame.YReference.filter { $0.Show && $0.Active }.map(\.ReferenceState)
        guard references.count == 1, let reference = references.first, reference.ClassId == 168,
              reference.ReferencePos.Numeric else { return nil }
        let terms = zip(names, values).map { MinitabProjectGraph.EffectPareto.Term(name: $0, value: $1) }
            .sorted { $0.value > $1.value }
        let chart = MinitabProjectGraph.EffectPareto(terms: terms, termAxis: termAxis, effectAxis: AxisLabelStates[1].text,
                                                   threshold: reference.ReferencePos.Value)
        return chart.isValid ? chart : nil
    }
}
