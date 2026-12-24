import Foundation

struct MinitabEmpiricalCDFDocument: Decodable {
    private typealias ArchiveColumn = MinitabHistogramDocument.FigureData.Column
    private typealias ArchiveScale = MinitabMarginalTickDocument.FigureData.Scale

    private struct FigureData: Decodable {
        struct State: Decodable {
            let ClassId: Int
            let ModelDist: Int
            let ComplementFunction: Bool
            let XReference: [Empty]
            let YReference: [Empty]
            let XPtile: [Empty]
            let YPtile: [Empty]
        }

        struct Model: Decodable {
            struct Coordinates: Decodable {
                let XCols: [ArchiveColumn]
                let YCols: [ArchiveColumn]
            }

            let ClassId: Int
            let Rows: MinitabCategoryPlotDocument.RowSelection
            let XYZColumns: [Coordinates]
            let DataCount: [Double]
            let Parameters: [[Double]]
        }

        struct AxisState: Decodable {
            struct Label: Decodable {
                struct Text: Decodable { let WorksheetVar: ArchiveColumn }
                let LabelText: Text
            }

            let AxisLabel: Label

            var text: String? {
                guard let values = AxisLabel.LabelText.WorksheetVar.values.TextData, values.count == 1 else { return nil }
                return values[0]
            }
        }

        struct Representation: Decodable {
            struct Entry: Decodable {
                struct Fields: Decodable { let Show: Bool }
                let Key: Int
                let Value: Fields
            }

            let GraphType: Int
            let DataReps: [Entry]
        }

        struct Legend: Decodable {
            struct Section: Decodable {
                struct Header: Decodable { let SectionHeader: [String] }
                struct Label: Decodable { let LabelStrings: [String] }
                let SectionHeader: Header
                let GroupLabels: [Label]
            }

            let LegendSection: [Section]
        }

        let ClassId: Int
        let FigureStateType: Int
        let FigureState: State
        let Panels: [Empty]
        let GraphModels: [Model]
        let AxisLabelStates: [AxisState]
        let ScaleStates: [ArchiveScale]
        let DataRepList: [Representation]
        let Legends: [Legend]
        let UseXLinearTranScale: Bool
        let UseYLinearTranScale: Bool
    }

    private struct Empty: Decodable {}
    private let Figure: FigureData

    func tables(title: String, subtitles: [String], footnotes: [String]) -> [MinitabProjectTable]? {
        let figure = Figure
        guard figure.ClassId == 227, figure.FigureStateType == 30, figure.FigureState.ClassId == 229,
              figure.FigureState.ModelDist == 0, !figure.FigureState.ComplementFunction,
              figure.FigureState.XReference.isEmpty, figure.FigureState.YReference.isEmpty,
              figure.FigureState.XPtile.isEmpty, figure.FigureState.YPtile.isEmpty,
              !figure.UseXLinearTranScale, !figure.UseYLinearTranScale,
              figure.Panels.count == 1, figure.GraphModels.count == 1,
              let model = figure.GraphModels.first, model.ClassId == 228, model.XYZColumns.count == 3,
              figure.DataRepList.count == 1, let representation = figure.DataRepList.first,
              representation.GraphType == 2, representation.DataReps.map(\.Key) == [45, 22, 46],
              representation.DataReps.allSatisfy(\.Value.Show),
              figure.AxisLabelStates.count == 2, let xLabel = figure.AxisLabelStates[0].text,
              let yLabel = figure.AxisLabelStates[1].text, figure.ScaleStates.count == 2 else { return nil }
        let xScale = figure.ScaleStates[0], yScale = figure.ScaleStates[1]
        // The curves store percentages, while the same figure's Y scale stores probabilities.
        guard xScale.CalcScaleType == 2, xScale.UnitsConverted == false,
              yScale.CalcScaleType == 16, yScale.UnitsConverted == true,
              let xDomain = xScale.AttrByModel?.first?.Value?.bounds,
              let yDomain = yScale.AttrByModel?.first?.Value?.bounds,
              let xTicks = xScale.tick?.WorksheetVar?.values, let yTicks = yScale.tick?.WorksheetVar?.values,
              [xTicks, yTicks].allSatisfy({ (1...2048).contains($0.count) && zip($0, $0.dropFirst()).allSatisfy(<) }),
              xTicks.allSatisfy(xDomain.contains), yTicks.allSatisfy(yDomain.contains),
              max(abs(yDomain.lowerBound), abs(yDomain.upperBound)) < Double.greatestFiniteMagnitude / 100 else { return nil }

        let count = model.DataCount.count
        guard (1...64).contains(count), model.Parameters.count == count,
              model.XYZColumns.allSatisfy({ $0.XCols.count == count && $0.YCols.count == count }),
              let names = seriesNames(xLabel: xLabel, count: count),
              let rawX = model.XYZColumns[2].XCols.first?.values.NumericData,
              !rawX.isEmpty, rawX.count <= WorkbookReading.maxCells / count,
              let selectedRows = model.Rows.indices(in: rawX.count, allowingAllRows: true) else { return nil }
        var remainingRows = Set(selectedRows.filter { Self.isValue(rawX[$0]) })
        // ModelDist is zero even for nonnormal fits. Verify the saved curve before accepting its label.
        let family: ContinuousDistribution
        switch subtitles.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "exponential": family = .exponential
        case "weibull": family = .weibull
        case "lognormal": family = .lognormal
        default: family = .normal
        }
        var series: [EmpiricalCDF.Series] = []
        for index in 0..<count {
            guard let curve = curve(index, model: model, family: family, name: names[index], rawX: rawX, remainingRows: &remainingRows) else { return nil }
            series.append(curve)
        }
        guard remainingRows.isEmpty else { return nil }
        return EmpiricalCDF.importedTables(series: series, title: title, xLabel: xLabel, yLabel: yLabel,
                                           xDomain: xDomain, yDomain: (yDomain.lowerBound * 100)...(yDomain.upperBound * 100),
                                           xTicks: xTicks, yTicks: yTicks.map { $0 * 100 }, subtitles: subtitles, footnotes: footnotes)
    }

    private func seriesNames(xLabel: String, count: Int) -> [String]? {
        if count == 1 { return [xLabel] }
        guard Figure.Legends.count == 1, let legend = Figure.Legends.first, legend.LegendSection.count == 1,
              let section = legend.LegendSection.first, section.GroupLabels.count == count,
              let heading = section.SectionHeader.SectionHeader.first, section.SectionHeader.SectionHeader.count == 1 else { return nil }
        let labels = section.GroupLabels.compactMap { label in
            label.LabelStrings.count == 1 ? label.LabelStrings.first : nil
        }
        guard labels.count == count, Set(labels).count == count else { return nil }
        return labels.map { heading + " = " + $0 }
    }

    private func curve(_ index: Int, model: FigureData.Model, family: ContinuousDistribution, name: String, rawX: [Double],
                       remainingRows: inout Set<Int>) -> EmpiricalCDF.Series? {
        let steps = model.XYZColumns[0], fitted = model.XYZColumns[1], observations = model.XYZColumns[2]
        let parameters = model.Parameters[index]
        guard let x = steps.XCols[index].values.NumericData, let y = steps.YCols[index].values.NumericData,
              x.count == y.count, x.count >= 3, x.count <= rawX.count + 2,
              x.allSatisfy(Self.isValue), zip(x, x.dropFirst()).allSatisfy(<=),
              y.first == 0, y.last == 100,
              let fitX = fitted.XCols[index].values.NumericData, let fitY = fitted.YCols[index].values.NumericData,
              fitX.count == fitY.count, (2...4096).contains(fitX.count),
              fitX.allSatisfy(Self.isValue),
              // Native sampling can place two estimates one representable value apart in reverse order.
              zip(fitX, fitX.dropFirst()).allSatisfy({ $0 <= $1.nextUp }),
              fitY.allSatisfy({ (0...100).contains($0) }),
              observations.XCols[index].values.NumericData == rawX,
              let rowPercent = observations.YCols[index].values.NumericData, rowPercent.count == rawX.count,
              let count = Int(exactly: model.DataCount[index]), (1...rawX.count).contains(count),
              parameters.count == (family == .exponential ? 1 : 2),
              parameters.allSatisfy(Self.isValue), let scale = parameters.last, scale > 0 else { return nil }
        if family != .normal {
            let second = family == .exponential ? 0 : scale
            guard (try? family.validate(first: parameters[0], second: second, third: 0)) != nil else { return nil }
            for (value, percent) in zip(fitX, fitY) {
                guard let expected = try? family.calculate("CDF", x: value, first: parameters[0], second: second, third: 0),
                      abs(expected - percent / 100) <= 1e-10 else { return nil }
            }
        }
        var rowsAtValue: [Double: [(row: Int, percent: Double)]] = [:]
        for row in rowPercent.indices where rowPercent[row] != WorkbookReading.minitabMissingNumber {
            guard remainingRows.remove(row) != nil, (0...100).contains(rowPercent[row]) else { return nil }
            rowsAtValue[rawX[row], default: []].append((row + 1, rowPercent[row]))
        }
        var cumulativeCount = 0
        var points: [EmpiricalCDF.Point] = []
        // At the right boundary the maximum can be the last point, without a trailing plateau.
        let end = y[y.count - 2] == 100 ? x.count - 1 : x.count
        for position in 1..<end {
            guard let rows = rowsAtValue.removeValue(forKey: x[position]),
                  rows.allSatisfy({ abs($0.percent - y[position]) <= 1e-10 }) else { return nil }
            cumulativeCount += rows.count
            guard abs(Double(cumulativeCount) / Double(count) - y[position] / 100) <= 1e-12 else { return nil }
            points.append(.init(x: x[position], probability: y[position] / 100, sourceRows: rows.map(\.row)))
        }
        guard cumulativeCount == count, rowsAtValue.isEmpty else { return nil }
        let fit = zip(fitX, fitY).map { EmpiricalCDF.Point(x: $0, probability: $1 / 100) }
        return .init(name: name, points: points, fit: fit, references: [],
                     summary: family == .normal ? .init(count: count, mean: parameters[0], standardDeviation: scale) : nil,
                     stepDomain: x[0]...x[x.count - 1])
    }

    private static func isValue(_ value: Double) -> Bool {
        value.isFinite && abs(value) != WorkbookReading.minitabMissingNumber
    }
}
