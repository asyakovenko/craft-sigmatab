import Foundation

enum MinitabBoxplotIntervalAnnotations {
    private static let tag = "Craft SigmaTab · Mean confidence interval "
    private static let referenceTag = "Craft SigmaTab · Null ratio"

    struct Set: Decodable {
        struct Element: Decodable {
            private struct Line: Decodable {
                struct Shape: Decodable {
                    struct Option: Decodable { let Value: Double? }
                    struct Coordinates: Decodable {
                        let WorksheetVar: MinitabHistogramDocument.FigureData.Column?
                        var values: [Double]? { WorksheetVar?.values.NumericData }
                    }
                    struct Style: Decodable {
                        let LineStart: Option?
                        let LineEnd: Option?
                    }
                    let ClassId: Int
                    let Unit: Option?
                    let XCoord: Coordinates?
                    let YCoord: Coordinates?
                    let PolylineAttrib: Style?
                }
                let Parent: String?
                let Tag: String?
                let Show: Bool?
                let ShapeState: Shape?
            }

            private struct Caption: Decodable {
                struct State: Decodable {
                    struct TextField: Decodable { let Value: String }
                    let Text: TextField
                }
                let Tag: String
                let Show: Bool?
                let StateObject: State
            }

            let subtitle: String?
            let footnote: String?
            private let line: Line?

            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                let key = try? fields.decode(Int.self, forKey: .Key)
                if key == 44 || key == 45, let caption = try? fields.decode(Caption.self, forKey: .Value),
                   caption.Show != false, !caption.StateObject.Text.Value.isEmpty {
                    subtitle = key == 44 && caption.Tag.hasPrefix("Subtitle:") ? caption.StateObject.Text.Value : nil
                    footnote = key == 45 && caption.Tag.hasPrefix("Footnote:") ? caption.StateObject.Text.Value : nil
                } else {
                    subtitle = nil
                    footnote = nil
                }
                if key == 48 {
                    line = try? fields.decode(Line.self, forKey: .Value)
                } else {
                    line = nil
                }
            }

            private enum CodingKeys: CodingKey { case Key, Value }

            func interval(parent: String) -> (index: Int, interval: MinitabProjectGraph.ConfidenceInterval)? {
                guard let line, line.Parent == parent, line.Show != false,
                      let name = line.Tag, name.hasPrefix(tag), let level = Double(name.dropFirst(tag.count)),
                      let shape = line.ShapeState, shape.ClassId == 30, shape.Unit?.Value == 1,
                      let x = shape.XCoord?.values, x.count == 2, x[0] == x[1],
                      let index = Int(exactly: x[0]), (1...2_048).contains(index),
                      let y = shape.YCoord?.values, y.count == 2, y.allSatisfy(\.isFinite), y[0] <= y[1],
                      let start = shape.PolylineAttrib?.LineStart?.Value, let end = shape.PolylineAttrib?.LineEnd?.Value,
                      (start == 0 || start == 1), (end == 0 || end == 1) else { return nil }
                let interval = MinitabProjectGraph.ConfidenceInterval(
                    lower: start == 0 ? y[0] : nil, upper: end == 0 ? y[1] : nil, level: level
                )
                return interval.isValid ? (index - 1, interval) : nil
            }

            func reference(parent: String) -> Double? {
                guard let line, line.Parent == parent, line.Show != false, line.Tag == referenceTag,
                      let shape = line.ShapeState, shape.ClassId == 30, shape.Unit?.Value == 1,
                      let y = shape.YCoord?.values, y.count == 2, y[0].isFinite, y[0] == y[1] else { return nil }
                return y[0]
            }
        }

        let GraphElements: [Element]?

        func intervals(parent: String) -> [Int: MinitabProjectGraph.ConfidenceInterval] {
            var result: [Int: MinitabProjectGraph.ConfidenceInterval] = [:]
            for element in GraphElements ?? [] {
                if let (index, interval) = element.interval(parent: parent) {
                    result[index] = interval
                }
            }
            return result
        }

        func horizontalReference(parent: String) -> Double? {
            GraphElements?.lazy.compactMap { $0.reference(parent: parent) }.first
        }
    }

    static func lines(for plots: TTestPlots, range: ClosedRange<Double>, parent: String) throws -> [[String: Any]] {
        try plots.samples.enumerated().map { index, sample in
            let group = Double(index + 1)
            return try line(x: [group, group], y: [sample.lower ?? range.lowerBound, sample.upper ?? range.upperBound],
                            index: index, tag: tag + String(plots.confidence), parent: parent,
                            openStart: sample.lower == nil, openEnd: sample.upper == nil)
        }
    }

    static func horizontalReference(_ value: Double, range: ClosedRange<Double>, parent: String) throws -> [String: Any] {
        try line(x: [range.lowerBound, range.upperBound], y: [value, value], index: 0, tag: referenceTag, parent: parent)
    }

    private static func line(x: [Double], y: [Double], index: Int, tag: String, parent: String,
                             openStart: Bool = false, openEnd: Bool = false) throws -> [String: Any] {
        let state: [String: Any] = [
            "ClassId": 30, "UnitDist": 2, "Unit": entered(1),
            "XCoord": try coordinates(x), "YCoord": try coordinates(y),
            "PolylineAttrib": style(openStart: openStart, openEnd: openEnd), "Class_Version": [1, 1, 1]
        ]
        // Minitab attaches UNIT 1 lines to the graph model that supplies the data transform.
        let line = MinitabGraphWriting.element(0, type: 48).merging([
            "Index": index, "Drawable": true, "Show": true, "Active": true, "CanBeDeleted": true,
            "Tag": tag, "Parent": parent, "AnnotationSubType": 0,
            "Auto": false, "ShapeState": state, "ListingOrder": 20_080, "Class_Version": [1, 1, 1, 1, 1]
        ]) { _, value in value }
        return ["Key": 48, "Value": line]
    }

    private static func entered(_ value: Double) -> [String: Any] {
        MinitabGraphWriting.setting(value).merging(["VarEntered": 2]) { _, value in value }
    }

    private static func coordinates(_ values: [Double]) throws -> [String: Any] {
        let column = Column(id: "C1", name: "C1", kind: .numeric, values: values.map(Cell.number))
        var variable = try MinitabWorksheetWriting.variable(column, number: 0, type: 3, identifier: "")
        variable["VarId"] = MinitabGraphWriting.variableID(0)
        return MinitabGraphWriting.emptyAxis.merging(["VarEntered": 3, "WorksheetVar": variable]) { _, value in value }
    }

    private static func style(openStart: Bool, openEnd: Bool) -> [String: Any] {
        ["ClassId": 0, "AttributeType": 1, "LineIsAnEdge": false, "LineType": 2, "Line": entered(1),
         "LineColorType": 2, "LineColor": entered(1), "LineBaseType": 2, "LineBase": entered(1),
         "LineSizeType": 2, "LineSize": entered(1), "LineStartType": 2, "LineStart": entered(openStart ? 1 : 0),
         "LineEndType": 2, "LineEnd": entered(openEnd ? 1 : 0), "Class_Version": [1, 3, 1]]
    }
}
