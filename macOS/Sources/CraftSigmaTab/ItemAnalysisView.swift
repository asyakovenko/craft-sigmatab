import SigmaCore
import SwiftUI

struct ItemAnalysisView: View {
    let result: ItemAnalysis.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            observations
            if result.sections.contains(.alpha) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Альфа Кронбаха").font(.headline)
                    Text(number(result.alpha)).font(.title2.weight(.semibold)).monospacedDigit()
                }
            }
            if result.sections.contains(.summary) { summary }
            if result.sections.contains(.omitted) { omissions }
            if result.sections.contains(.correlation) {
                ItemValueMatrix(title: "Корреляционная матрица", names: result.variables) { row, column in
                    number(result.correlation[row][column])
                }
            }
            if result.sections.contains(.covariance) {
                ItemValueMatrix(title: "Ковариационная матрица", names: result.variables) { row, column in
                    number(result.covariance[row][column])
                }
            }
            if let values = result.observations {
                ScatterPlotMatrix(names: result.variables, columns: values)
            }
        }
    }

    private var observations: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Наблюдения · \(result.count)   Пункты · \(result.variables.count)")
            if result.excluded > 0 { Text("Исключено строк с пропусками · \(result.excluded)") }
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private var summary: some View {
        let header = ["Пункт", "N", "Среднее", "Ст. отклонение"]
        let values = Array(zip(result.variables, result.summaries)) + [("Сумма", result.total)]
        let rows = values.map { [$0.0, String(result.count), number($0.1.mean), number($0.1.deviation)] }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Пункты и сумма").font(.headline)
            AnalysisResultsTable(header: header, rows: rows)
        }
    }

    private var omissions: some View {
        let header = ["Исключённый пункт", "Ср. суммы", "Ст. откл.", "r с остальными", "Множ. R²", "α"]
        let rows = zip(result.variables, result.omissions).map { name, omitted in
            [name, number(omitted.summary.mean), number(omitted.summary.deviation), number(omitted.adjustedCorrelation),
             number(omitted.multipleRSquared), number(omitted.alpha)]
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Исключение одного пункта").font(.headline)
            if result.standardized {
                Text("Суммы по стандартизованным пунктам").font(.caption).foregroundStyle(.secondary)
            }
            AnalysisResultsTable(header: header, rows: rows)
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.fractionLength(4))) ?? "—"
    }
}

private struct ItemValueMatrix: View {
    let title: String
    let names: [String]
    let value: (Int, Int) -> String
    @State private var rowPage = 0
    @State private var columnPage = 0
    private let pageSize = 12

    var body: some View {
        let columns = page(columnPage)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if names.count > pageSize {
                HStack {
                    pages("Строки", selection: $rowPage)
                    pages("Столбцы", selection: $columnPage)
                }.fixedSize()
            }
            AnalysisResultsTable(header: ["Пункт"] + columns.map { names[$0] },
                                 rows: page(rowPage).map { row in
                [names[row]] + columns.map { value(row, $0) }
            })
        }
    }

    private func page(_ index: Int) -> Range<Int> {
        index * pageSize..<min(names.count, (index + 1) * pageSize)
    }

    private func pages(_ label: String, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(0..<((names.count + pageSize - 1) / pageSize), id: \.self) { index in
                let bounds = page(index)
                Text("\(bounds.lowerBound + 1)–\(bounds.upperBound)").tag(index)
            }
        }
    }
}

struct ScatterPlotMatrix: View {
    private let names: [String]
    private let columns: [[Double?]]
    private let correlation: CorrelationMatrixPlot?

    init(names: [String], columns: [[Double]]) {
        self.names = names
        self.columns = columns.map { $0.map(Optional.some) }
        correlation = nil
    }

    init(correlation: CorrelationMatrixPlot, xPage: Int = 0, yPage: Int = 0) {
        _xPage = State(initialValue: xPage)
        _yPage = State(initialValue: yPage)
        names = correlation.names
        columns = correlation.columns
        self.correlation = correlation
    }
    @State private var xPage = 0
    @State private var yPage = 0
    @Environment(\.workspacePrintLayout) private var printLayout
    private let perPage = 3

    private var xIndices: Range<Int> {
        if let split = correlation?.rowVariables { return split..<names.count }
        if correlation?.boundaryLabels == true {
            if correlation?.layout == .LL { return 0..<(names.count - 1) }
            if correlation?.layout == .UR { return 1..<names.count }
        }
        return names.indices
    }

    private var yIndices: Range<Int> {
        if let split = correlation?.rowVariables { return 0..<split }
        if correlation?.boundaryLabels == true {
            if correlation?.layout == .LL { return 1..<names.count }
            if correlation?.layout == .UR { return 0..<(names.count - 1) }
        }
        return names.indices
    }

    private var usesBoundary: Bool { correlation?.boundaryLabels ?? true }

    private func pageCount(_ indices: Range<Int>) -> Int { (indices.count + perPage - 1) / perPage }

    private func page(_ index: Int, in indices: Range<Int>) -> Range<Int> {
        let start = min(indices.lowerBound + index * perPage, indices.upperBound)
        return start..<min(start + perPage, indices.upperBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if correlation?.isStandalone != true {
                Text(correlation == nil ? "Матрица диаграмм с LOWESS" : "Матрица диаграмм рассеяния").font(.headline)
            }
            if printLayout {
                if pageCount(xIndices) > 1 || pageCount(yIndices) > 1 {
                    Text("Столбцы: \(page(xPage, in: xIndices).map { names[$0] }.joined(separator: ", ")) · Строки: \(page(yPage, in: yIndices).map { names[$0] }.joined(separator: ", "))")
                        .font(.caption)
                }
                matrixGrid
            } else {
                HStack {
                    if pageCount(xIndices) > 1 { pagePicker("Столбцы", selection: $xPage, indices: xIndices) }
                    if pageCount(yIndices) > 1 { pagePicker("Строки", selection: $yPage, indices: yIndices) }
                }.fixedSize()
                ScrollView(.horizontal) { matrixGrid }
            }
        }
    }

    var printParts: [WorkspacePrinting.ReportPart] {
        guard let correlation else { return [] }
        return (0..<pageCount(yIndices)).flatMap { y in
            (0..<pageCount(xIndices)).map { x in
                .view(AnyView(ScatterPlotMatrix(correlation: correlation, xPage: x, yPage: y)), keepTogether: true)
            }
        }
    }

    private var cellHeight: CGFloat { printLayout && correlation?.isStandalone == true ? 110 : 132 }

    private var matrixGrid: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            if usesBoundary {
                GridRow {
                    Text("Y / X").foregroundStyle(.secondary)
                    ForEach(page(xPage, in: xIndices), id: \.self) { Text(names[$0]).fontWeight(.semibold) }
                }
            }
            ForEach(page(yPage, in: yIndices), id: \.self) { row in
                GridRow {
                    if usesBoundary { Text(names[row]).fontWeight(.semibold).gridColumnAlignment(.trailing) }
                    ForEach(page(xPage, in: xIndices), id: \.self) { column in
                        cell(row: row, column: column)
                    }
                }
            }
        }.font(.caption)
    }

    private func pagePicker(_ title: String, selection: Binding<Int>, indices: Range<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(0..<pageCount(indices), id: \.self) { index in
                let range = page(index, in: indices)
                Text("\(range.lowerBound - indices.lowerBound + 1)–\(range.upperBound - indices.lowerBound)").tag(index)
            }
        }
    }

    @ViewBuilder
    private func cell(row: Int, column: Int) -> some View {
        if row == column, !usesBoundary {
            Text(names[row]).fontWeight(.semibold).frame(width: 188, height: cellHeight)
                .background(.quaternary.opacity(0.23), in: RoundedRectangle(cornerRadius: 5))
        } else if row == column || (correlation?.layout == .LL && row < column) || (correlation?.layout == .UR && row > column) {
            Color.clear.frame(width: 188, height: cellHeight).accessibilityHidden(true)
        } else {
            let points = zip(columns[column], columns[row]).compactMap { x, y -> (Double, Double)? in
                guard let x, let y else { return nil }
                return (x, y)
            }
            ItemScatter(x: points.map { $0.0 }, y: points.map { $0.1 },
                        xName: names[column], yName: names[row], showsSmoother: correlation == nil,
                        summary: correlation?.summary(row: row, column: column), cellHeight: cellHeight)
                .id(row * names.count + column)
        }
    }
}

private struct ItemScatter: View {
    let x: [Double]
    let y: [Double]
    let xName: String
    let yName: String
    let showsSmoother: Bool
    let summary: String?
    let cellHeight: CGFloat
    @State private var curve: [Lowess.Point] = []

    private struct Axis {
        let low: Double
        let high: Double
        let scale: Double

        init(_ values: [Double], curve: [Double] = []) {
            low = min(values.min() ?? 0, curve.min() ?? .infinity)
            high = max(values.max() ?? 0, curve.max() ?? -.infinity)
            scale = max(abs(low), abs(high), Double.leastNormalMagnitude)
        }

        func fraction(_ value: Double) -> Double {
            guard high > low else { return 0.5 }
            let scaledLow = low / scale, scaledHigh = high / scale
            if scaledLow == scaledHigh { return (value - low) / (high - low) }
            return (value / scale - scaledLow) / (scaledHigh - scaledLow)
        }

        var labels: (String, String) {
            let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
            return (low.formatted(format), high.formatted(format))
        }
    }

    var body: some View {
        let horizontal = Axis(x)
        let vertical = Axis(y, curve: curve.map(\.y))
        VStack(alignment: .leading, spacing: 3) {
            if let summary {
                Text(summary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(spacing: 4) {
                VStack {
                    Text(vertical.labels.1)
                    Spacer()
                    Text(vertical.labels.0)
                }.monospacedDigit()
                Canvas { context, size in
                    let inset: CGFloat = 4
                    func plot(_ a: Double, _ b: Double) -> CGPoint {
                        CGPoint(x: inset + horizontal.fraction(a) * (size.width - 2 * inset),
                                y: inset + (1 - vertical.fraction(b)) * (size.height - 2 * inset))
                    }
                    var dots = Path()
                    var occupied = Set<Int>()
                    let width = Int(size.width) + 1
                    for (a, b) in zip(x, y) {
                        let p = plot(a, b)
                        let location = Int(p.y.rounded()) * width + Int(p.x.rounded())
                        guard occupied.insert(location).inserted else { continue }
                        dots.addEllipse(in: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4))
                    }
                    context.fill(dots, with: .color(Color.accentColor.opacity(0.72)))
                    var line = Path()
                    if let first = curve.first { line.move(to: plot(first.x, first.y)) }
                    for point in curve.dropFirst() { line.addLine(to: plot(point.x, point.y)) }
                    context.stroke(line, with: .color(.orange), lineWidth: 1.5)
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.quaternary))
            }
            HStack {
                Text(horizontal.labels.0)
                Spacer()
                Text(horizontal.labels.1)
            }.monospacedDigit()
        }
        .font(.system(size: 9))
        .padding(8)
        .frame(width: 188, height: cellHeight)
        .background(.quaternary.opacity(0.23), in: RoundedRectangle(cornerRadius: 5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Диаграмма \(yName) по \(xName). Число наблюдений — \(x.count).",
                             showsSmoother ? "Линия LOWESS." : summary].compactMap { $0 }.joined(separator: " "))
        .task {
            guard showsSmoother else { return }
            let work = Task.detached(priority: .userInitiated) { [x, y] in
                try Lowess.fit(x: x, y: y) { try Task.checkCancellation() }
            }
            let points = await withTaskCancellationHandler { try? await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled, let points { curve = points }
        }
    }
}
