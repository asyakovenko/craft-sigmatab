import AppKit
import Charts
import SigmaCore
import SwiftUI

struct CorrespondenceView: View {
    typealias Analysis = CorrespondenceAnalysis
    let result: Analysis.Result
    let store: (([Column]) -> Void)?

    private enum Page: String, Identifiable {
        case dimensions = "Компоненты"
        case rows = "Строки"
        case columns = "Столбцы"
        case tables = "Таблицы"
        case maps = "Карты"
        var id: Self { self }
    }

    @State private var page = Page.dimensions
    @State private var axis = 0
    @State private var tableIndex = 0
    @State private var mapIndex = 0
    @State private var axisPair = 0
    @State private var labels: Bool?

    private var pages: [Page] {
        var pages: [Page] = [.dimensions, .rows, .columns]
        if !result.display.tables.isEmpty { pages.append(.tables) }
        if !result.display.maps.isEmpty { pages.append(.maps) }
        return pages
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("Раздел", selection: $page) {
                    ForEach(pages) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                Spacer()
                if let store {
                    Menu("Записать на исходный лист") {
                        ForEach(Analysis.Output.allCases) { output in
                            Button(output.rawValue) { store(result.output(output)) }
                        }
                    }.fixedSize()
                }
            }
            switch page {
            case .dimensions: dimensions
            case .rows: profiles(result.rows, supplementary: result.supplementaryRows)
            case .columns: profiles(result.columns, supplementary: result.supplementaryColumns)
            case .tables:
                Picker("Таблица", selection: $tableIndex) {
                    ForEach(result.display.tables.indices, id: \.self) { Text(result.display.tables[$0].rawValue).tag($0) }
                }.fixedSize()
                CorrespondenceTableView(result: result, kind: result.display.tables[tableIndex]).id(tableIndex)
            case .maps: maps
            }
        }
    }

    private var dimensions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 22) {
                metric("Частота", result.count.formatted(.number.precision(.fractionLength(0))))
                metric("Общая инерция", formatted(result.totalInertia))
                metric("χ²", formatted(result.chiSquare))
                metric("p", result.pValue < 0.0001 ? "< 0,0001" : formatted(result.pValue))
            }
            CorrespondenceSpectrumTable(spectrum: result.spectrum)
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
    }

    @ViewBuilder private func profiles(_ active: [Analysis.Profile], supplementary: [Analysis.Profile]) -> some View {
        if result.retained > 1 {
            Picker("Ось", selection: $axis) {
                ForEach(0..<result.retained, id: \.self) { Text(String($0 + 1)).tag($0) }
            }.fixedSize()
        }
        CorrespondenceProfileTable(profiles: active, axis: axis)
        if !supplementary.isEmpty {
            Text("Дополнительные профили").font(.headline)
            CorrespondenceProfileTable(profiles: supplementary, axis: axis)
        }
    }

    private var showLabels: Bool {
        labels ?? (result.rows.count + result.columns.count + result.supplementaryRows.count +
                   result.supplementaryColumns.count <= 50)
    }

    private var maps: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Карта", selection: $mapIndex) {
                    ForEach(result.display.maps.indices, id: \.self) { Text(result.display.maps[$0].rawValue).tag($0) }
                }
                if result.display.axes.count > 1 {
                    Picker("Оси", selection: $axisPair) {
                        ForEach(result.display.axes.indices, id: \.self) { index in
                            let pair = result.display.axes[index]
                            Text(pair.y.map { "\($0) и \(pair.x)" } ?? String(pair.x)).tag(index)
                        }
                    }
                }
                Toggle("Подписи", isOn: Binding(get: { showLabels }, set: { labels = $0 })).toggleStyle(.checkbox)
            }.fixedSize()
            CorrespondenceMapView(result: result, map: result.display.maps[mapIndex], axes: result.display.axes[axisPair],
                                  showLabels: showLabels)
        }
    }
}

struct CorrespondenceSpectrumTable: View {
    let spectrum: [CorrespondenceAnalysis.Dimension]
    var histogram = false

    var body: some View {
        let header = ["Ось", "Инерция", "Доля", "Накопленная доля"] + (histogram ? ["Относительная инерция"] : [])
        let maximum = spectrum.first?.inertia ?? 0
        let rows = spectrum.enumerated().map { index, axis in
            let values = [String(index + 1), formatted(axis.inertia), formatted(axis.proportion), formatted(axis.cumulative)]
            guard histogram else { return values }
            let share = maximum > 0 ? min(1, axis.inertia / maximum) : 0
            return values + [String(repeating: "▮", count: Int((20 * share).rounded()))]
        }
        AnalysisResultsTable(header: header, rows: rows)
    }
}

struct CorrespondenceProfileTable: View {
    let profiles: [CorrespondenceAnalysis.Profile]
    let axis: Int
    @State private var page = 0
    private let pageSize = 20

    var body: some View {
        let rows = profiles.dropFirst(page * pageSize).prefix(pageSize).map { point in
            [point.name, formatted(point.quality), formatted(point.mass), formatted(point.inertia),
             formatted(point.principal[axis]), formatted(point.standard[axis]),
             formatted(point.correlation[axis]), formatted(point.contribution[axis])]
        }
        VStack(alignment: .leading, spacing: 8) {
            if profiles.count > pageSize {
                HStack {
                    Button("Назад") { page -= 1 }.disabled(page == 0)
                    Text("\(page * pageSize + 1)–\(min((page + 1) * pageSize, profiles.count)) из \(profiles.count)")
                        .font(.caption).monospacedDigit()
                    Button("Далее") { page += 1 }.disabled((page + 1) * pageSize >= profiles.count)
                }
            }
            AnalysisResultsTable(header: ["Профиль", "Качество", "Масса", "Инерция", "Координата", "Стандартная", "Корр.", "Вклад"],
                                 rows: rows)
        }
    }
}

private struct CorrespondenceTableView: View {
    let result: CorrespondenceAnalysis.Result
    let kind: CorrespondenceAnalysis.TableKind
    @State private var rowPage = 0
    @State private var columnPage = 0
    private let pageSize = 12

    var body: some View {
        let transposed = kind == .columnProfiles
        let rows = transposed ? result.columns : result.rows
        let columns = transposed ? result.rows : result.columns
        let rowIndices = page(rowPage, count: rows.count), columnIndices = page(columnPage, count: columns.count)
        let totals = kind == .observed || kind == .expected
        let masses = kind == .rowProfiles || kind == .columnProfiles
        let header = ["Профиль"] + columnIndices.map { columns[$0].name } + (masses ? ["Масса"] : totals ? ["Итого"] : [])
        var values = rowIndices.map { i in
            let cells = columnIndices.map { j in formatted(result.value(kind, row: transposed ? j : i, column: transposed ? i : j),
                                                             whole: kind == .observed) }
            let margin = masses ? [formatted(rows[i].mass)] : totals ? [formatted(rows[i].mass * result.count, whole: kind == .observed)] : []
            return [rows[i].name] + cells + margin
        }
        if totals {
            values.append(["Итого"] + columnIndices.map { formatted(columns[$0].mass * result.count, whole: kind == .observed) }
                           + [formatted(result.count, whole: kind == .observed)])
        }
        if masses { values.append(["Масса"] + columnIndices.map { formatted(columns[$0].mass) } + [""]) }
        return VStack(alignment: .leading, spacing: 8) {
            if rows.count > pageSize || columns.count > pageSize {
                HStack {
                    if rows.count > pageSize { pages("Строки", count: rows.count, selection: $rowPage) }
                    if columns.count > pageSize { pages("Столбцы", count: columns.count, selection: $columnPage) }
                }.fixedSize()
            }
            AnalysisResultsTable(header: header, rows: values)
        }
    }

    private func page(_ index: Int, count: Int) -> Range<Int> {
        index * pageSize..<min(count, (index + 1) * pageSize)
    }

    private func pages(_ label: String, count: Int, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(0..<((count + pageSize - 1) / pageSize), id: \.self) { index in
                let range = page(index, count: count)
                Text("\(range.lowerBound + 1)–\(range.upperBound)").tag(index)
            }
        }
    }
}

struct CorrespondenceMapView: View {
    typealias Analysis = CorrespondenceAnalysis
    private let rows: [Analysis.Profile]
    private let columns: [Analysis.Profile]
    private let supplementaryRows: [Analysis.Profile]
    private let supplementaryColumns: [Analysis.Profile]
    private let spectrum: [Analysis.Dimension]
    private let columnLegend: String
    let map: Analysis.Map
    let axes: Analysis.AxisPair
    let showLabels: Bool
    @State private var hovered: Int?

    init(result: Analysis.Result, map: Analysis.Map, axes: Analysis.AxisPair, showLabels: Bool) {
        rows = result.rows
        columns = result.columns
        supplementaryRows = result.display.showSupplementary ? result.supplementaryRows : []
        supplementaryColumns = result.display.showSupplementary ? result.supplementaryColumns : []
        spectrum = result.spectrum
        columnLegend = "Столбцы"
        self.map = map
        self.axes = axes
        self.showLabels = showLabels
    }

    init(result: MultipleCorrespondence.Result, axes: Analysis.AxisPair, showLabels: Bool) {
        rows = []
        columns = result.columns
        supplementaryRows = []
        supplementaryColumns = result.display.showSupplementary ? result.supplementary : []
        spectrum = result.spectrum
        columnLegend = "Категории"
        map = .columns
        self.axes = axes
        self.showLabels = showLabels
    }

    private struct Point: Identifiable {
        let id: Int
        let name: String
        let x: Double
        let y: Double
        let row: Bool
        let supplementary: Bool
        var color: Color { row ? .teal : .purple }
    }

    private struct Location {
        let point: Point
        let center: CGPoint

        func distance(to location: CGPoint) -> CGFloat {
            hypot(center.x - location.x, center.y - location.y)
        }
    }

    private struct MapLabel: Identifiable {
        let point: Point
        let frame: CGRect
        var id: Int { point.id }
    }

    private var points: [Point] {
        var points: [Point] = []
        func append(_ profiles: [Analysis.Profile], rows: Bool, standard: Bool, supplementary: Bool) {
            for profile in profiles {
                let horizontal = axes.x - 1
                let x = standard ? profile.standard[horizontal] : profile.principal[horizontal]
                let y = axes.y.flatMap { axis in standard ? profile.standard[axis - 1] : profile.principal[axis - 1] }
                guard let x, axes.y == nil || y != nil else { continue }
                points.append(Point(id: points.count, name: profile.name, x: x, y: y ?? 0,
                                    row: rows, supplementary: supplementary))
            }
        }
        if map != .columns {
            append(rows, rows: true, standard: map == .asymmetricColumns, supplementary: false)
            append(supplementaryRows, rows: true, standard: map == .asymmetricColumns, supplementary: true)
        }
        if map != .rows {
            append(columns, rows: false, standard: map == .asymmetricRows, supplementary: false)
            append(supplementaryColumns, rows: false, standard: map == .asymmetricRows, supplementary: true)
        }
        return points
    }

    var body: some View {
        let points = points
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                RuleMark(x: .value("Ноль", 0.0)).foregroundStyle(.secondary.opacity(0.45))
                if axes.y != nil {
                    RuleMark(y: .value("Ноль", 0.0)).foregroundStyle(.secondary.opacity(0.45))
                }
                ForEach(points) { point in
                    PointMark(x: .value("X", point.x), y: .value("Y", point.y))
                        .symbol { symbol(row: point.row, supplementary: point.supplementary) }
                        .accessibilityLabel(point.name)
                        .accessibilityValue("X \(formatted(point.x)), Y \(formatted(point.y))")
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let plotFrame = proxy.plotFrame {
                        let frame = geometry[plotFrame]
                        let locations = points.compactMap { point -> Location? in
                            guard let x = proxy.position(forX: point.x), let y = proxy.position(forY: point.y) else { return nil }
                            return Location(point: point, center: CGPoint(x: frame.minX + x, y: frame.minY + y))
                        }
                        ZStack {
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let pointer):
                                        let nearest = locations.min { $0.distance(to: pointer) < $1.distance(to: pointer) }
                                        hovered = nearest.flatMap { $0.distance(to: pointer) < 13 ? $0.point.id : nil }
                                    case .ended: hovered = nil
                                    }
                                }
                            ForEach(placedLabels(locations, in: frame)) { label in
                                Text(label.point.name)
                                    .font(.system(size: 10)).lineLimit(1)
                                    .foregroundStyle(label.point.color)
                                    .padding(.horizontal, 3)
                                    .background(.background.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                                    .position(x: label.frame.midX, y: label.frame.midY)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            .chartXAxisLabel(axis(axes.x))
            .chartYAxisLabel(axes.y.map(axis) ?? "")
            .chartYAxis(axes.y == nil ? .hidden : .automatic)
            .frame(height: 390)
            HStack(spacing: 16) {
                if map != .columns { legend("Строки", row: true) }
                if map != .rows { legend(columnLegend, row: false) }
                if points.contains(where: \.supplementary) {
                    Text("Контур — дополнительный профиль").foregroundStyle(.secondary)
                }
            }.font(.caption)
        }
    }

    private func placedLabels(_ locations: [Location], in plot: CGRect) -> [MapLabel] {
        var ordered: [Location] = []
        if let hovered, let selected = locations.first(where: { $0.point.id == hovered }) {
            ordered.append(selected)
        }
        if showLabels {
            ordered += locations.filter { $0.point.supplementary && $0.point.id != hovered }
            ordered += locations.filter { !$0.point.supplementary && $0.point.id != hovered }
        }
        var labels: [MapLabel] = []
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10)]
        for location in ordered {
            let width = (location.point.name as NSString).size(withAttributes: attributes).width + 8
            guard width <= plot.width else { continue }
            let x = location.center.x, y = location.center.y
            let centers = [CGPoint(x: x, y: y - 12), CGPoint(x: x, y: y + 12),
                           CGPoint(x: x + width / 2 + 7, y: y), CGPoint(x: x - width / 2 - 7, y: y)]
            let candidates = centers.map { CGRect(x: $0.x - width / 2, y: $0.y - 7, width: width, height: 14) }
            if let frame = candidates.first(where: { candidate in
                plot.contains(candidate) && !labels.contains { $0.frame.intersects(candidate) }
            }) {
                labels.append(MapLabel(point: location.point, frame: frame))
            }
        }
        return labels
    }

    private func symbol(row: Bool, supplementary: Bool) -> some View {
        let color: Color = row ? .teal : .purple
        return Group {
            if row {
                if supplementary { Circle().strokeBorder(color, lineWidth: 1.5) }
                else { Circle().fill(color) }
            } else {
                if supplementary { Rectangle().strokeBorder(color, lineWidth: 1.5) }
                else { Rectangle().fill(color) }
            }
        }.frame(width: 8, height: 8)
    }

    private func legend(_ label: String, row: Bool) -> some View {
        HStack(spacing: 6) { symbol(row: row, supplementary: false); Text(label) }
    }

    private func axis(_ index: Int) -> String {
        let share = spectrum[index - 1].proportion.formatted(.percent.precision(.fractionLength(1)))
        return "Ось \(index) · \(share)"
    }
}

private func formatted(_ value: Double?, whole: Bool = false) -> String {
    value?.formatted(.number.grouping(.never).precision(.fractionLength(whole ? 0 : 4))) ?? "—"
}
