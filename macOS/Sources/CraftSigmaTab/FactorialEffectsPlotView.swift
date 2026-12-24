import Charts
import SigmaCore
import SwiftUI

struct FactorialEffectsPlotView: View {
    @Environment(\.workspacePrintLayout) private var printLayout
    let tables: [MinitabProjectTable]

    var settings: MinitabProjectTable? = nil

    var body: some View {
        let values = tables.flatMap { $0.rows.compactMap { $0[2].number } }
        let options = settings?.rows.first
        let raw = options?.count == 6
        let main = raw && options?[1].text == "MAIN"
        let reference = main ? options?[2].number : nil
        let observed = values + [reference].compactMap { $0 }
        let lo = observed.min() ?? 0, hi = observed.max() ?? 1
        let padding = lo == hi ? max(1, abs(lo) * 0.05) : (raw ? (hi - lo) * 0.08 : 0)
        let fixedMin = raw ? options?[3].number : nil, fixedMax = raw ? options?[4].number : nil
        let lower = fixedMin ?? min(lo - padding, fixedMax.map { $0 - max(1, padding) } ?? lo)
        let upper = fixedMax ?? max(hi + padding, fixedMin.map { $0 + max(1, padding) } ?? hi)
        let domain = min(lower, upper)...max(lower, upper)
        VStack(alignment: .leading, spacing: 20) {
            if raw, let title = settings?.title {
                VStack(spacing: 2) {
                    Text(title).font(.headline)
                    Text("Средние по данным").font(.caption)
                }.frame(maxWidth: .infinity)
            }
            if let settings, settings.section == TaguchiAnalysis.interactionMatrixSection {
                if let title = settings.title { Text(title).font(.headline) }
                taguchiMatrix(settings, domain: domain)
            } else if raw, let factors = settings?.rows.map({ $0[0].text }), factors.count > 2, !main {
                horizontalPanels {
                    Grid {
                        ForEach(factors.indices, id: \.self) { i in
                            GridRow {
                                ForEach(factors.indices, id: \.self) { j in
                                    if i == j { Text(factors[i]) }
                                    else if let table = tables.first(where: { $0.headers.prefix(2).elementsEqual([factors[j], factors[i]]) }) {
                                        panel(table, domain: domain).frame(width: 240)
                                    } else { Color.clear.frame(width: 40, height: 1) }
                                }
                            }
                        }
                    }
                }
            } else if settings == nil && tables.contains(where: { $0.rows.first?[0].number != nil }) {
                let mainPanels = tables.filter { $0.headers[1].isEmpty }
                if !mainPanels.isEmpty {
                    let means = mainPanels.flatMap { $0.rows.compactMap { $0[2].number } }
                    let shared = (means.min() ?? lo)...(means.max() ?? hi)
                    horizontalPanels {
                        HStack {
                            ForEach(mainPanels.indices,id:\.self) { i in panel(mainPanels[i],domain:shared).frame(width:230) }
                        }
                    }
                }
                ForEach(tables.indices,id:\.self) { i in
                    if !tables[i].headers[1].isEmpty {
                        let means = tables[i].rows.compactMap { $0[2].number }
                        panel(tables[i],domain:(means.min() ?? lo)...(means.max() ?? hi))
                    }
                }
            } else if main && printLayout {
                let columns = tables.count > 4 ? 3 : 2
                ForEach(Array(stride(from: 0, to: tables.count, by: columns)), id: \.self) { start in
                    HStack {
                        ForEach(start..<min(start + columns, tables.count), id: \.self) { index in
                            panel(tables[index], domain: domain, reference: reference).frame(width: columns == 3 ? 200 : 250)
                        }
                    }
                }
            } else if main {
                horizontalPanels {
                    HStack {
                        ForEach(tables.indices, id: \.self) { index in
                            panel(tables[index], domain: domain, reference: reference).frame(width: 250)
                        }
                    }
                }
            } else {
                ForEach(tables.indices, id: \.self) { index in panel(tables[index], domain: domain) }
            }
        }
    }

    private func taguchiMatrix(_ settings: MinitabProjectTable, domain: ClosedRange<Double>) -> some View {
        let axes = settings.rows.filter { $0.count == 2 }
        let rows = axes.compactMap { $0[0] == .missing ? nil : $0[0].text }
        let columns = axes.compactMap { $0[1] == .missing ? nil : $0[1].text }
        return horizontalPanels {
            Grid(alignment: .topLeading) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ForEach(columns, id: \.self) { Text($0).font(.subheadline) }
                }
                ForEach(rows, id: \.self) { row in
                    GridRow {
                        Text(row).font(.subheadline)
                        ForEach(columns, id: \.self) { column in
                            if let table = tables.first(where: { $0.headers.prefix(2).elementsEqual([column, row]) }) {
                                panel(table, domain: domain).frame(width: 240)
                            } else {
                                Color.clear.frame(width: 240, height: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func horizontalPanels<Panels: View>(@ViewBuilder content: () -> Panels) -> some View {
        ViewThatFits(in: .horizontal) {
            content().fixedSize(horizontal: true, vertical: false)
            ScrollView(.horizontal) { content() }
        }
    }

    private func panel(_ table: MinitabProjectTable, domain: ClosedRange<Double>, reference: Double? = nil) -> some View {
        let axis = table.headers[0], legend = table.headers[1], measure = table.headers[2]
        var seen = Set<String>()
        let levels = table.rows.map { $0[0].text }.filter { seen.insert($0).inserted }
        let grouped = !legend.isEmpty
        let measureInCaption = settings == nil && measure != "Среднее"
        return VStack(alignment: .leading, spacing: 6) {
            if settings == nil || !grouped { Text(table.title ?? axis).font(.headline) }
            if settings == nil, let section = table.section {
                Text(measureInCaption ? measure : section.replacingOccurrences(of: "FACPLOT · ", with: ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            let continuous = settings == nil && table.rows.first?[0].number != nil
            let chart = Chart {
                if let reference {
                    RuleMark(y: .value("Общая средняя", reference)).lineStyle(StrokeStyle(dash: [5, 4])).foregroundStyle(.secondary)
                }
                ForEach(table.rows.indices, id: \.self) { index in
                    if let mean = table.rows[index][2].number {
                        let level = table.rows[index][0].text, series = table.rows[index][1].text
                        let line = LineMark(x: .value(axis, level), y: .value(measure, mean), series: .value(legend, series))
                            .foregroundStyle(by: .value(legend, series))
                        let point = PointMark(x: .value(axis, level), y: .value(measure, mean))
                            .foregroundStyle(by: .value(legend, series))
                        if !grouped && settings?.section == RawEffectsPlot.optionsSection && series == "Центр" {
                            PointMark(x: .value(axis, level), y: .value(measure, mean))
                                .symbol(.square).foregroundStyle(.red).accessibilityLabel("Центральная точка")
                        } else if continuous, let x = table.rows[index][0].number {
                            LineMark(x:.value(axis,x),y:.value(measure,mean),series:.value(legend,series))
                                .foregroundStyle(by:.value(legend,series)).lineStyle(by:.value(legend,series))
                        } else if settings != nil && grouped {
                            line.lineStyle(by: .value(legend, series))
                            point.symbol(by: .value(legend, series))
                        } else {
                            line
                            point
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks(position: settings == nil && !continuous ? .trailing : .leading) }
            .chartYScale(domain: domain, range: .plotDimension(padding: 10))
            .chartXAxisLabel(axis)
            .chartYAxisLabel(measureInCaption ? "" : (settings == nil ? measure : "Среднее"))
            .chartLegend(position: settings == nil ? .bottom : .trailing)
            .chartLegend(grouped ? .visible : .hidden)
            .frame(height: 205)
            .accessibilityLabel(table.title ?? axis)
            if settings != nil {
                chart.chartXScale(domain:levels)
                    .chartForegroundStyleScale(range: [Color.blue, .red, .green, .purple, .orange, .brown, .cyan])
                    .chartSymbolScale(range: [BasicChartSymbolShape.circle, .square, .diamond, .triangle, .plus, .cross])
            } else if continuous {
                let xs = table.rows.compactMap { $0[0].number }
                chart.chartXScale(domain:(xs.min() ?? 0)...(xs.max() ?? 1),range:.plotDimension(padding:6))
                    .chartForegroundStyleScale(range:[Color.blue,.red,.green,.purple,.orange,.brown,.cyan])
                    .chartLegend(position:.trailing)
            } else { chart.chartXScale(domain:levels) }
        }
    }
}
