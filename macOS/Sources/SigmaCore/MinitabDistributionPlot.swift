import Foundation

public struct MinitabDistributionPlot: Codable, Equatable, Sendable {
    public struct ShadeLabel: Codable, Equatable, Sendable {
        public let x: Double
        public let height: Double?
        public let text: String
    }

    public let points: [ProbabilityDistributionPlot.Point]
    public let shadeLabels: [ShadeLabel]
    public let subtitles: [String]
    public let footnotes: [String]

    var massSeries: [ProbabilityDistributionPlot.Series]? = nil

    var isValid: Bool {
        guard [subtitles, footnotes].allSatisfy({ $0.count <= 32 && $0.allSatisfy { $0.utf8.count <= 4096 } }) else { return false }
        if let series = massSeries {
            guard points.isEmpty, (1...16).contains(series.count),
                  let low = series.compactMap({ $0.points.first?.x }).min(),
                  let high = series.compactMap({ $0.points.last?.x }).max(), (high - low).isFinite,
                  series.allSatisfy({ row in
                      row.discrete && !row.name.isEmpty && row.name.utf8.count <= 4096
                          && (1...5000).contains(row.points.count)
                          && zip(row.points, row.points.dropFirst()).allSatisfy { $0.x < $1.x }
                          && row.points.allSatisfy { $0.x.isFinite && (0...1).contains($0.height) }
                          && row.points.reduce(0.0) { $0 + $1.height } <= 1.000000001
                          && (row.points.allSatisfy { $0.shadedRegion == -1 }
                              || (series.count == 1 && row.points.allSatisfy { (0...1).contains($0.shadedRegion) }))
                  }) else { return false }
            return validLabels(in: low...high)
        }
        guard (2...5_004).contains(points.count), let first = points.first, let last = points.last,
              last.x > first.x, (last.x - first.x).isFinite else { return false }
        // A single continuous curve can have one interval or two distinct tails.
        var regions: [Int] = []
        var previous: ProbabilityDistributionPlot.Point?
        for point in points {
            guard point.x.isFinite, point.height.isFinite, point.height >= 0 else { return false }
            if let previous {
                guard point.x >= previous.x,
                      point.x != previous.x || point.shadedRegion == previous.shadedRegion else { return false }
            }
            if regions.last != point.shadedRegion {
                guard regions.count < 3 else { return false }
                regions.append(point.shadedRegion)
            }
            previous = point
        }
        switch regions {
        case [0], [1], [0, 1], [1, 0], [0, 1, 0], [1, 2], [1, 0, 2]: break
        default: return false
        }
        return validLabels(in: first.x...last.x)
    }

    private func validLabels(in domain: ClosedRange<Double>) -> Bool {
        shadeLabels.count <= 4 && shadeLabels.allSatisfy {
            domain.contains($0.x) && ($0.height.map { $0.isFinite && $0 >= 0 } ?? true)
                && !$0.text.isEmpty && $0.text.utf8.count <= 128
        }
    }
}

struct MinitabDistributionPlotDocument: Decodable {
    private typealias ArchiveColumn = MinitabHistogramDocument.FigureData.Column

    private struct FigureData: Decodable {
        struct Panel: Decodable {
            struct FrameData: Decodable { let BorderLabels: [BorderLabel] }
            let Frame: FrameData
        }
        struct Model: Decodable {
            let ClassId: Int
            let XDataMin: Double
            let XDataMax: Double
        }
        struct Layer: Decodable {
            struct Entry: Decodable { let Key: Int; let Value: Curve }
            let GraphType: Int
            let DataReps: [Entry]
        }
        let ClassId: Int
        let FigureStateType: Int
        let UseXLinearTranScale: Bool
        let UseYLinearTranScale: Bool
        let Panels: [Panel]
        struct Legend: Decodable {
            struct Section: Decodable {
                struct Label: Decodable { let LabelStrings: [String] }
                struct Group: Decodable { let DataRepState: Curve.State }
                let GroupLabels: [Label]
                let LegendGeomGroups: [Group]
            }
            let LegendSection: [Section]
        }
        let Legends: [Legend]?
        let GraphModels: [Model]
        let DataRepList: [Layer]
    }

    private struct BorderLabel: Decodable {
        struct State: Decodable {
            struct Text: Decodable { let WorksheetVar: ArchiveColumn }
            let LabelText: Text
        }
        let ClassId: Int
        let Show: Bool
        let OutsideDataRegion: Bool
        let XLabelPosition: Double
        let YLabelPosition: Double
        let BorderLabelState: State

        var annotation: MinitabDistributionPlot.ShadeLabel? {
            guard ClassId == 45, let text = BorderLabelState.LabelText.WorksheetVar.values.TextData,
                  text.count == 1 else { return nil }
            return .init(x: XLabelPosition, height: OutsideDataRegion ? nil : YLabelPosition, text: text[0])
        }
    }

    private struct Curve: Decodable {
        struct State: Decodable {
            let ClassId: Int
            let ShadeArea: Int
            let ShadeXValues: Bool?
            let ShadeBoundary1: Double?
            let ShadeBoundary2: Double?
        }
        enum Source: Decodable {
            case inline(State), legend(String)

            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let path = try? value.decode(String.self) { self = .legend(path) }
                else { self = .inline(try value.decode(State.self)) }
            }
        }
        let ModelAttrIndex: Int?
        let Show: Bool
        let DataRepState: Source
        let X: [Double]
        let Y: [Double]
        let ShadeLabels: [String?]
    }

    private let Figure: FigureData

    private func bars(_ layer: FigureData.Layer, path: String, labels: [BorderLabel],
                      subtitles: [String], footnotes: [String]) -> MinitabDistributionPlot? {
        let count = layer.DataReps.count
        guard (1...16).contains(count), Figure.GraphModels.count == count, labels.count <= 64 else { return nil }
        var series: [ProbabilityDistributionPlot.Series] = []
        var annotations: [MinitabDistributionPlot.ShadeLabel] = []
        for (index, entry) in layer.DataReps.enumerated() {
            let curve = entry.Value, model = Figure.GraphModels[index]
            guard entry.Key == 62, curve.Show, curve.ModelAttrIndex == index, model.ClassId == 606,
                  (1...5000).contains(curve.X.count), curve.X.count == curve.Y.count,
                  let first = curve.X.first, let last = curve.X.last,
                  model.XDataMin <= first, last <= model.XDataMax else { return nil }
            let state: Curve.State
            let name: String
            switch curve.DataRepState {
            case .inline(let saved):
                guard count == 1 else { return nil }
                state = saved
                name = subtitles.first ?? ProbabilityDistributionPlot.title
            case .legend(let link):
                guard link == "/\(path)/Figure/Legends/0/LegendSection/\(index)/LegendGeomGroups/0/DataRepState",
                      let legends = Figure.Legends, legends.count == 1, legends[0].LegendSection.count == count else { return nil }
                let section = legends[0].LegendSection[index]
                guard section.LegendGeomGroups.count == 1, section.GroupLabels.count == 1 else { return nil }
                state = section.LegendGeomGroups[0].DataRepState
                name = section.GroupLabels[0].LabelStrings.joined(separator: " ")
            }
            guard state.ClassId == 610 else { return nil }
            let region = ProbabilityDistributionPlot.Region(rawValue: state.ShadeArea)
            var lower = -Double.infinity, upper = Double.infinity
            if state.ShadeArea != 0 {
                guard count == 1, state.ShadeXValues == true, let x = state.ShadeBoundary1, x.isFinite else { return nil }
                switch region {
                case .right: lower = x
                case .left: upper = x
                case .middle:
                    guard let end = state.ShadeBoundary2, end.isFinite, x < end else { return nil }
                    lower = x
                    upper = end
                default: return nil
                }
                let prefix = "/\(path)/Figure/Panels/0/Frame/BorderLabels/"
                let links = curve.ShadeLabels.prefix(3).compactMap { $0 }
                guard Set(links).count == links.count else { return nil }
                for link in links {
                    guard let i = Int(link.dropFirst(prefix.count)), link == prefix + String(i),
                          labels.indices.contains(i), let label = labels[i].annotation else { return nil }
                    if labels[i].Show { annotations.append(label) }
                }
            }
            let points = zip(curve.X, curve.Y).map { x, y in
                ProbabilityDistributionPlot.Point(x: x, height: y, shadedRegion: region == nil ? -1 : (lower...upper).contains(x) ? 1 : 0)
            }
            series.append(.init(name: name, discrete: true, points: points))
        }
        let result = MinitabDistributionPlot(points: [], shadeLabels: annotations, subtitles: subtitles,
                                              footnotes: footnotes, massSeries: series)
        return result.isValid ? result : nil
    }

    func plot(path: String, subtitles: [String], footnotes: [String]) -> MinitabDistributionPlot? {
        guard Figure.ClassId == 605, Figure.FigureStateType == 62,
              !Figure.UseXLinearTranScale, !Figure.UseYLinearTranScale,
              Figure.Panels.count == 1, let panel = Figure.Panels.first,
              Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == 66 else { return nil }
        if layer.DataReps.first?.Key == 62 {
            return bars(layer, path: path, labels: panel.Frame.BorderLabels, subtitles: subtitles, footnotes: footnotes)
        }
        guard Figure.GraphModels.count == 1, let model = Figure.GraphModels.first, model.ClassId == 606,
              layer.DataReps.count == 1, let entry = layer.DataReps.first, entry.Key == 61,
              entry.Value.Show, case let .inline(state) = entry.Value.DataRepState, state.ClassId == 609 else { return nil }
        let curve = entry.Value
        guard (2...5_000).contains(curve.X.count), curve.X.count == curve.Y.count,
              curve.X.allSatisfy(\.isFinite), zip(curve.X, curve.X.dropFirst()).allSatisfy(<=),
              curve.Y.allSatisfy({ $0 >= 0 && $0.isFinite }),
              let rawMin = curve.X.first, let rawMax = curve.X.last, (rawMax - rawMin).isFinite,
              rawMin <= model.XDataMin, model.XDataMin < model.XDataMax, model.XDataMax <= rawMax else { return nil }
        let domain = model.XDataMin...model.XDataMax
        let region = ProbabilityDistributionPlot.Region(rawValue: state.ShadeArea)
        guard region != nil || state.ShadeArea == 0 else { return nil }

        // Minitab stores exact cutoffs in border labels, independently of their display precision.
        let prefix = "/" + path + "/Figure/Panels/0/Frame/BorderLabels/"
        let labels = panel.Frame.BorderLabels
        guard labels.count <= 64 else { return nil }
        let slots: [Int]
        switch region {
        case nil: slots = []
        case .left, .right: slots = [0, 1]
        case .middle: slots = [0, 1, 2]
        case .both: slots = [0, 1, 2, 3]
        }
        var cuts: [Double] = []
        var annotations: [MinitabDistributionPlot.ShadeLabel] = []
        for slot in slots {
            guard curve.ShadeLabels.indices.contains(slot), let link = curve.ShadeLabels[slot], link.hasPrefix(prefix),
                  let index = Int(link.dropFirst(prefix.count)), link == prefix + String(index),
                  labels.indices.contains(index), let label = labels[index].annotation,
                  domain.contains(label.x), (label.height == nil) == slot.isMultiple(of: 2) else { return nil }
            if slot.isMultiple(of: 2) { cuts.append(label.x) }
            if labels[index].Show { annotations.append(label) }
        }
        guard zip(cuts, cuts.dropFirst()).allSatisfy(<) else { return nil }

        func shade(_ x: Double) -> Int {
            switch region {
            case nil: return 0
            case .left: return x <= cuts[0] ? 1 : 0
            case .right: return x >= cuts[0] ? 1 : 0
            case .middle: return x >= cuts[0] && x <= cuts[1] ? 1 : 0
            case .both: return x <= cuts[0] ? 1 : (x >= cuts[1] ? 2 : 0)
            }
        }
        var points: [ProbabilityDistributionPlot.Point] = []
        for (x, y) in zip(curve.X, curve.Y) where domain.contains(x) {
            if points.last?.x == x, points.last?.height == y { continue }
            points.append(.init(x: x, height: y, shadedRegion: shade(x)))
        }
        for x in Set(cuts + [domain.lowerBound, domain.upperBound]) where !curve.X.contains(x) {
            // Add exact endpoints on the saved polyline when they fall between two samples.
            guard let next = curve.X.firstIndex(where: { $0 > x }), next > 0 else { return nil }
            let previous = next - 1
            let fraction = (x - curve.X[previous]) / (curve.X[next] - curve.X[previous])
            let height = (1 - fraction) * curve.Y[previous] + fraction * curve.Y[next]
            let insertion = points.firstIndex(where: { $0.x > x }) ?? points.endIndex
            points.insert(.init(x: x, height: height, shadedRegion: shade(x)), at: insertion)
        }
        let result = MinitabDistributionPlot(points: points, shadeLabels: annotations, subtitles: subtitles, footnotes: footnotes)
        return result.isValid ? result : nil
    }
}
