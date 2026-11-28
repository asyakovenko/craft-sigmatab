import SigmaCore
import SwiftUI

struct MultipleCorrespondenceView: View {
    let result: MultipleCorrespondence.Result
    let store: (([Column]) -> Void)?

    private enum Page: String, Identifiable {
        case spectrum = "Компоненты"
        case categories = "Категории"
        case indicator = "Индикаторы"
        case burt = "Таблица Бёрта"
        case map = "Карта"
        var id: Self { self }
    }

    @State private var page = Page.spectrum
    @State private var axis = 0
    @State private var axisPair = 0
    @State private var showLabels = true

    private var pages: [Page] {
        var pages: [Page] = [.spectrum, .categories]
        if result.indicator != nil { pages.append(.indicator) }
        if result.burt != nil { pages.append(.burt) }
        if result.display.columnPlot { pages.append(.map) }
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
                    Button("Записать координаты") { store(result.coordinates()) }
                }
            }
            switch page {
            case .spectrum:
                HStack(spacing: 22) {
                    metric("Наблюдения", result.observations.formatted())
                    metric("Переменные", result.variables.formatted())
                    metric("Категории", result.columns.count.formatted())
                    metric("Общая инерция", result.totalInertia.formatted(.number.precision(.fractionLength(4))))
                }
                CorrespondenceSpectrumTable(spectrum: result.spectrum, histogram: true)
            case .categories:
                if result.retained > 1 {
                    Picker("Ось", selection: $axis) {
                        ForEach(0..<result.retained, id: \.self) { Text(String($0 + 1)).tag($0) }
                    }.fixedSize()
                }
                CorrespondenceProfileTable(profiles: result.columns, axis: axis)
                if !result.supplementary.isEmpty {
                    Text("Дополнительные категории").font(.headline)
                    CorrespondenceProfileTable(profiles: result.supplementary, axis: axis)
                }
            case .indicator:
                if let indicator = result.indicator {
                    MultipleCorrespondenceTable(names: result.columns.map(\.name), rowCount: indicator.count,
                                                rowLabel: { String($0 + 1) },
                                                value: { indicator[$0].contains($1) ? "1" : "0" })
                }
            case .burt:
                if let burt = result.burt {
                    let names = result.columns.map(\.name)
                    MultipleCorrespondenceTable(names: names, rowCount: burt.count, rowLabel: { names[$0] },
                                                value: { String(burt[$0][$1]) })
                }
            case .map:
                HStack {
                    if result.display.axes.count > 1 {
                        Picker("Оси", selection: $axisPair) {
                            ForEach(result.display.axes.indices, id: \.self) { index in
                                let pair = result.display.axes[index]
                                Text(pair.y.map { "\($0) и \(pair.x)" } ?? String(pair.x)).tag(index)
                            }
                        }
                    }
                    Toggle("Подписи", isOn: $showLabels).toggleStyle(.checkbox)
                }.fixedSize()
                CorrespondenceMapView(result: result, axes: result.display.axes[axisPair], showLabels: showLabels)
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
    }
}

struct MultipleCorrespondenceTable: View {
    let names: [String]
    let rowCount: Int
    let rowLabel: (Int) -> String
    let value: (Int, Int) -> String
    @State private var rowPage = 0
    @State private var columnPage = 0
    private let pageSize = 12

    var body: some View {
        let rowIndices = page(rowPage, count: rowCount), columnIndices = page(columnPage, count: names.count)
        VStack(alignment: .leading, spacing: 8) {
            if rowCount > pageSize || names.count > pageSize {
                HStack {
                    if rowCount > pageSize { pages("Строки", count: rowCount, selection: $rowPage) }
                    if names.count > pageSize { pages("Категории", count: names.count, selection: $columnPage) }
                }.fixedSize()
            }
            AnalysisResultsTable(header: ["Строка"] + columnIndices.map { names[$0] },
                                 rows: rowIndices.map { row in [rowLabel(row)] + columnIndices.map { value(row, $0) } })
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
