import CoreTransferable
import PDFKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ReportAnalysisReference: Codable, Transferable {
    let projectID: UUID
    let runID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "app.craft.sigmatab.report-analysis", conformingTo: .data))
    }
}

struct ProjectReportView<AnalysisContent: View>: View {
    let report: SigmaProject.Report
    let project: SigmaProject
    let workspace: Workspace
    var isPrinting = false
    var analysisPDF: ((AnalysisRun) throws -> PDFDocument)? = nil
    var binnedParts: ((AnalysisRun, [BinnedScatterPlot]) -> [WorkspacePrinting.ReportPart])? = nil
    let analysisContent: (AnalysisRun) -> AnalysisContent

    private typealias Item = SigmaProject.Report.Item
    private enum TextFieldKind {
        case title, text(UUID?), caption(UUID)

        var label: String {
            switch self {
            case .title: "Название отчёта"
            case .text: "Текст отчёта"
            case .caption: "Подпись результата"
            }
        }
    }

    private struct TextDraft: Identifiable {
        let id = UUID()
        let field: TextFieldKind
        let text: String
    }

    @State private var draft: TextDraft?

    var body: some View {
        WorkspaceZoomScrollView(zoom: workspace.zoom(for: .report(report.id))) { reportContent }
        .dropDestination(for: ReportAnalysisReference.self) { references, _ in
            let valid = references.filter { reference in
                reference.projectID == workspace.projectID && project.runs.contains { $0.id == reference.runID }
            }
            guard !valid.isEmpty else { return false }
            workspace.editReport(report.id) { report in
                report.items += valid.map { .init(.analysis(runID: $0.runID, caption: "")) }
            }
            return true
        }
        .sheet(item: $draft) { draft in
            ReportTextDialog(label: draft.field.label, value: draft.text) { value in
                commitText(value, field: draft.field)
            }
        }
    }

    var reportContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(report.title).font(isPrinting ? .custom("Helvetica", size: 28).weight(.semibold) : .system(size: 28, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if !isPrinting {
                HStack {
                    Button("Переименовать") { draft = .init(field: .title, text: report.title) }
                    Button("Добавить текст") { draft = .init(field: .text(nil), text: "") }
                    Menu("Добавить результат") {
                        ForEach(project.runs) { run in
                            Button(run.title) { appendResult(run.id) }
                        }
                    }
                    .disabled(project.runs.isEmpty)
                    Menu("Таблица или график") {
                        ForEach(project.runs.filter { $0.minitabTables?.isEmpty == false || $0.minitabGraphs?.isEmpty == false }) { run in
                            Menu(run.title) { outputMenu(run) }
                        }
                    }
                    .accessibilityLabel("Добавить таблицу или график")
                    .disabled(!project.runs.contains { $0.minitabTables?.isEmpty == false || $0.minitabGraphs?.isEmpty == false })
                }
            }
            if report.items.isEmpty && !isPrinting {
                ContentUnavailableView("Отчёт пуст", systemImage: "doc.text",
                                       description: Text("Добавьте результат анализа или текст."))
            }
            ForEach(Array(report.items.enumerated()), id: \.element.id) { index, item in
                itemContent(item, at: index)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor
    func printDocument() throws -> PDFDocument {
        func needsPagination(_ run: AnalysisRun) -> Bool {
            run.controlCharts?.isEmpty == false || run.fullyNestedANOVA != nil ||
            WorkspacePrinting.standaloneMatrixTables(run) != nil ||
            WorkspacePrinting.standaloneBinnedPanels(run) != nil ||
            WorkspacePrinting.standaloneParallelTables(run) != nil ||
            run.minitabGraphs?.contains(where: MinitabImportedGraphView.needsPagination) == true
        }
        let hasPaginatedOutput = report.items.contains {
            if case .output(_, .figure, _) = $0.content { return true }
            if case .output(_, .table, _) = $0.content { return true }
            if case .output(let id, .graph(let index), _) = $0.content,
               let graphs = project.runs.first(where: { $0.id == id })?.minitabGraphs,
               graphs.indices.contains(index), printableMarginalGraphWithReferenceList(graphs[index]) != nil { return true }
            if case .analysis(let id, _) = $0.content, analysisPDF != nil,
               let run = project.runs.first(where: { $0.id == id }), needsPagination(run) { return true }
            return false
        }
        guard hasPaginatedOutput else { return try WorkspacePrinting.report(reportContent) }
        var parts: [WorkspacePrinting.ReportPart] = [
            .view(AnyView(Text(report.title).font(.custom("Helvetica", size: 28).weight(.semibold)).accessibilityAddTraits(.isHeader)), keepTogether: false)
        ]
        for (index, item) in report.items.enumerated() {
            if case .analysis(let id, let caption) = item.content, let analysisPDF,
               let run = project.runs.first(where: { $0.id == id }), needsPagination(run) {
                if let binnedParts, let panels = WorkspacePrinting.standaloneBinnedPanels(run) {
                    parts += binnedParts(run, panels)
                } else {
                    parts.append(.document(try analysisPDF(run)))
                }
                if !caption.isEmpty { parts.append(.view(AnyView(Text(caption).font(.custom("Helvetica", size: 12)).foregroundStyle(.secondary)), keepTogether: false)) }
                if index < report.items.count - 1 { parts.append(.view(AnyView(Divider()), keepTogether: false)) }
            } else if case .output(let id, .table(let tableIndex), let caption) = item.content,
               let run = project.runs.first(where: { $0.id == id }), let tables = run.minitabTables,
               tables.indices.contains(tableIndex) {
                for table in run.inferenceDisplayTable(tables[tableIndex]).projectReportTables { parts.append(.table(table)) }
                if !caption.isEmpty { parts.append(.view(AnyView(Text(caption).font(.custom("Helvetica", size: 12)).foregroundStyle(.secondary)), keepTogether: false)) }
                if index < report.items.count - 1 { parts.append(.view(AnyView(Divider()), keepTogether: false)) }
            } else if case .output(let id, .graph(let graphIndex), let caption) = item.content,
                      let graphs = project.runs.first(where: { $0.id == id })?.minitabGraphs,
                      graphs.indices.contains(graphIndex),
                      let graphParts = printableMarginalGraphWithReferenceList(graphs[graphIndex]) {
                parts += graphParts
                if !caption.isEmpty { parts.append(.view(AnyView(Text(caption).font(.custom("Helvetica", size: 12)).foregroundStyle(.secondary)), keepTogether: false)) }
                if index < report.items.count - 1 { parts.append(.view(AnyView(Divider()), keepTogether: false)) }
            } else if case .output(let id, .figure, let caption) = item.content,
               let run = project.runs.first(where: { $0.id == id }),
               let figure = ResultOutputExport.reportFigure(run) {
                parts.append(.view(AnyView(Text(run.title).font(.custom("Helvetica", size: 13).weight(.semibold))), keepTogether: false, keepWithNext: true))
                if case .ecdf(let tables) = figure, let ecdfParts = printableECDFWithReferenceLists(tables, run: run) {
                    parts += ecdfParts
                } else {
                    let views = printableFigure(figure, run: run)
                    for (position, part) in views.enumerated() {
                        parts.append(.view(part.view, keepTogether: part.keepTogether,
                                           keepWithNext: position == views.count - 1 && !caption.isEmpty))
                    }
                }
                if !caption.isEmpty { parts.append(.view(AnyView(Text(caption).font(.custom("Helvetica", size: 12)).foregroundStyle(.secondary)), keepTogether: false)) }
                if index < report.items.count - 1 { parts.append(.view(AnyView(Divider()), keepTogether: false)) }
            } else {
                parts.append(.view(AnyView(itemContent(item, at: index)), keepTogether: false))
            }
        }
        return try WorkspacePrinting.reportParts(parts)
    }

    private func printableMarginalGraphWithReferenceList(_ graph: MinitabProjectGraph) -> [WorkspacePrinting.ReportPart]? {
        guard let rows = MinitabImportedGraphView.marginalReferenceRows(graph), !rows.isEmpty else { return nil }
        return [.view(AnyView(MinitabImportedGraphView(graph: graph, showMarginalReferenceList: false)), keepTogether: false),
                .coloredTextRows(rows)]
    }

    private func printableECDFWithReferenceLists(_ tables: [MinitabProjectTable], run: AnalysisRun) -> [WorkspacePrinting.ReportPart]? {
        let panels = EmpiricalCDF.panels(in: tables)
        let plots = panels.isEmpty ? EmpiricalCDF(tables: tables).map { [$0] } ?? [] : panels.map(\.plot)
        guard let first = plots.first, plots.contains(where: { ECDFReferenceLabels.visible(in: $0).count > 1 }) else { return nil }
        var parts: [WorkspacePrinting.ReportPart] = []
        if !first.subtitles.isEmpty {
            parts.append(.view(AnyView(ECDFPanelHeader(plot: first, showTitle: false)), keepTogether: false))
        }
        func appendLabels(_ index: Int, _ range: Range<Int>) {
            let plot = plots[index]
            let labels = ECDFReferenceLabels.visible(in: plot)
            guard labels.count > 1 else { return }
            let selected = labels.filter { range.contains($0.series) }
            guard !selected.isEmpty else { return }
            let multiple = plot.series.count > 1
            let headers = multiple ? ["Ряд", "Значение"] : ["Значение"]
            let rows = selected.map { multiple ? [$0.name, $0.text] : [$0.text] }
            let title = panels.isEmpty || panels[index].name.isEmpty
                ? "Процентильные линии" : "Процентильные линии — \(panels[index].name)"
            parts.append(.textRows(title: title, headers: headers, rows: rows))
        }
        if plots.contains(where: { $0.series.count > 10 }) {
            for index in plots.indices {
                let plot = plots[index]
                for start in stride(from: 0, to: plot.series.count, by: 10) {
                    let range = start..<min(start + 10, plot.series.count)
                    let chart = VStack(alignment: .leading, spacing: 5) {
                        if !panels.isEmpty, !panels[index].name.isEmpty { Text(panels[index].name).font(.custom("Helvetica", size: 12)) }
                        EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil, legendRange: range,
                                         showAnnotations: false, showReferenceList: false)
                    }
                    parts.append(.view(AnyView(chart), keepTogether: true))
                    appendLabels(index, range)
                }
            }
        } else {
            let columns = panels.isEmpty ? 1 : min(3, max(1, panels[0].layout.columns ?? 1))
            for start in stride(from: 0, to: plots.count, by: columns) {
                let end = min(start + columns, plots.count)
                let chart = HStack(alignment: .top, spacing: 14) {
                    ForEach(start..<end, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 5) {
                            if !panels.isEmpty, !panels[index].name.isEmpty { Text(panels[index].name).font(.custom("Helvetica", size: 12)) }
                            EmpiricalCDFView(plot: plots[index], inputs: run.inputs, brushing: nil,
                                             showAnnotations: false, showReferenceList: false)
                        }.frame(minWidth: 220, maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                parts.append(.view(AnyView(chart), keepTogether: true))
                for index in start..<end { appendLabels(index, 0..<plots[index].series.count) }
            }
        }
        if !first.footnotes.isEmpty { parts.append(.view(AnyView(ECDFPanelFootnotes(plot: first)), keepTogether: false)) }
        return parts
    }

    private func printableFigure(_ figure: ResultOutputExport.Part, run: AnalysisRun) -> [(view: AnyView, keepTogether: Bool)] {
        switch figure {
        case .ecdf(let tables):
            let panels = EmpiricalCDF.panels(in: tables)
            let plots = panels.isEmpty ? EmpiricalCDF(tables: tables).map { [$0] } ?? [] : panels.map(\.plot)
            guard let first = plots.first else { return [(AnyView(missingOutput), false)] }
            var parts: [(view: AnyView, keepTogether: Bool)] = []
            if !first.subtitles.isEmpty { parts.append((AnyView(ECDFPanelHeader(plot: first, showTitle: false)), false)) }
            let columns = panels.isEmpty ? 1 : min(3, max(1, panels[0].layout.columns ?? 1))
            if plots.contains(where: { $0.series.count > 10 }) {
                for index in plots.indices {
                    for start in stride(from: 0, to: plots[index].series.count, by: 10) {
                        let range = start..<min(start + 10, plots[index].series.count)
                        parts.append((AnyView(VStack(alignment: .leading, spacing: 5) {
                            if !panels.isEmpty, !panels[index].name.isEmpty { Text(panels[index].name).font(.custom("Helvetica", size: 12)) }
                            EmpiricalCDFView(plot: plots[index], inputs: run.inputs, brushing: nil,
                                              legendRange: range, showAnnotations: false)
                        }), ECDFReferenceLabels.visible(in: plots[index]).count <= 1))
                    }
                }
            } else {
                for start in stride(from: 0, to: plots.count, by: columns) {
                    let end = min(start + columns, plots.count)
                    let keepTogether = !plots[start..<end].contains { ECDFReferenceLabels.visible(in: $0).count > 1 }
                    parts.append((AnyView(HStack(alignment: .top, spacing: 14) {
                        ForEach(start..<end, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 5) {
                                if !panels.isEmpty, !panels[index].name.isEmpty { Text(panels[index].name).font(.custom("Helvetica", size: 12)) }
                                EmpiricalCDFView(plot: plots[index], inputs: run.inputs, brushing: nil, showAnnotations: false)
                            }.frame(minWidth: 220, maxWidth: .infinity, alignment: .topLeading)
                        }
                    }), keepTogether))
                }
            }
            if !first.footnotes.isEmpty { parts.append((AnyView(ECDFPanelFootnotes(plot: first)), false)) }
            return parts
        case .marginalPlot(let tables):
            guard let plot = MarginalPlot(tables: tables) else { return [(AnyView(missingOutput), false)] }
            if plot.groupLabels.count > 10 {
                return stride(from: 0, to: plot.groupLabels.count, by: 10).map { start in
                    let range = start..<min(start + 10, plot.groupLabels.count)
                    return (AnyView(MarginalPlotView(plot: plot, accent: .workspaceAccent,
                                                     legendRange: range, isDocumentImage: true)), true)
                }
            }
            return [(AnyView(MarginalPlotView(plot: plot, accent: .workspaceAccent, isDocumentImage: true)), true)]
        case .binnedScatter(let tables):
            return BinnedScatterPlot.plots(in: tables).map { (AnyView(BinnedScatterPlotView(plot: $0.plot)), true) }
        case .twoVarianceSummary(let summary):
            return [(AnyView(TwoVarianceSummaryView(summary: summary)), true)]
        default: return [(AnyView(missingOutput), false)]
        }
    }

    private func itemContent(_ item: Item, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isPrinting {
                HStack {
                    Spacer()
                    Menu {
                        switch item.content {
                        case .text(let text):
                            Button("Изменить текст") { draft = .init(field: .text(item.id), text: text) }
                        case .analysis(let runID, let caption), .output(let runID, _, let caption):
                            Button("Изменить подпись") { draft = .init(field: .caption(item.id), text: caption) }
                            Button("К исходному результату") { workspace.selection = .result(runID) }
                                .disabled(!project.runs.contains { $0.id == runID })
                        }
                        Button("Переместить выше") { moveItem(item.id, offset: -1) }.disabled(index == 0)
                        Button("Переместить ниже") { moveItem(item.id, offset: 1) }.disabled(index == report.items.count - 1)
                        Button("Удалить из отчёта", role: .destructive) {
                            workspace.editReport(report.id) { $0.items.removeAll { $0.id == item.id } }
                        }
                    } label: {
                        Label("Действия блока", systemImage: "ellipsis.circle")
                    }
                    .labelStyle(.iconOnly)
                    .menuIndicator(.hidden)
                }
            }
            switch item.content {
            case .text(let text):
                Text(text).font(isPrinting ? .custom("Helvetica", size: 13) : nil).textSelection(.enabled)
            case .analysis(let id, let caption):
                if let run = project.runs.first(where: { $0.id == id }) {
                    analysisContent(run)
                } else {
                    Label("Исходный результат недоступен", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                if !caption.isEmpty { Text(caption).font(isPrinting ? .custom("Helvetica", size: 12) : .callout).foregroundStyle(.secondary) }
            case .output(let id, let selection, let caption):
                outputContent(selection, run: project.runs.first(where: { $0.id == id }))
                if !caption.isEmpty { Text(caption).font(isPrinting ? .custom("Helvetica", size: 12) : .callout).foregroundStyle(.secondary) }
            }
            if index < report.items.count - 1 { Divider() }
        }
    }

    private func appendResult(_ id: UUID) {
        workspace.editReport(report.id) { $0.items.append(.init(.analysis(runID: id, caption: ""))) }
    }

    @ViewBuilder
    private func outputMenu(_ run: AnalysisRun) -> some View {
        let figure = ResultOutputExport.reportFigure(run)
        if let tables = run.minitabTables, !tables.isEmpty {
            let indices = tables.indices.filter { index in
                switch figure {
                case .ecdf?: return !EmpiricalCDF.isPlotTable(tables[index])
                case .marginalPlot?: return !MarginalPlot.isPlotTable(tables[index])
                case .binnedScatter?: return false
                case .twoVarianceSummary?: return !TwoVarianceSummary.isPlotTable(tables[index])
                default: return true
                }
            }
            if !indices.isEmpty {
                Section("Таблицы") {
                    ForEach(indices, id: \.self) { index in
                        Button(tables[index].title ?? tables[index].section ?? "Таблица \(index + 1)") {
                            appendOutput(.table(index), runID: run.id)
                        }
                    }
                }
            }
        }
        if figure != nil {
            Section("Графики") {
                Button("График результата") { appendOutput(.figure, runID: run.id) }
            }
        }
        if let graphs = run.minitabGraphs, !graphs.isEmpty {
            Section("Графики") {
                ForEach(graphs.indices, id: \.self) { index in
                    Button(graphs[index].title.isEmpty ? "График \(index + 1)" : graphs[index].title) {
                        appendOutput(.graph(index), runID: run.id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func outputContent(_ selection: Item.Output, run: AnalysisRun?) -> some View {
        switch selection {
        case .table(let index):
            if let run, let tables = run.minitabTables, tables.indices.contains(index) {
                let parts = run.inferenceDisplayTable(tables[index]).projectReportTables
                ForEach(parts.indices, id: \.self) { part in
                    let table = parts[part]
                    if let title = table.title ?? table.section {
                        Text(title).font(isPrinting ? .custom("Helvetica", size: 13).weight(.semibold) : .headline)
                    }
                    DisplayedDataTable(table: table)
                }
            } else {
                missingOutput
            }
        case .graph(let index):
            if let graphs = run?.minitabGraphs, graphs.indices.contains(index) {
                MinitabImportedGraphView(graph: graphs[index])
            } else {
                missingOutput
            }
        case .figure:
            if let run, let figure = ResultOutputExport.reportFigure(run) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(run.title).font(isPrinting ? .custom("Helvetica", size: 13).weight(.semibold) : .headline)
                    figureContent(figure, run: run)
                }
            } else {
                missingOutput
            }
        }
    }

    @ViewBuilder
    private func figureContent(_ figure: ResultOutputExport.Part, run: AnalysisRun) -> some View {
        switch figure {
        case .ecdf(let tables):
            let panels = EmpiricalCDF.panels(in: tables)
            if let first = panels.first {
                VStack(alignment: .leading, spacing: 10) {
                    ECDFPanelHeader(plot: first.plot, showTitle: false)
                    panelGrid(count: panels.count, layout: first.layout) { index in
                        let panel = panels[index]
                        if !panel.name.isEmpty { Text(panel.name).font(isPrinting ? .custom("Helvetica", size: 12) : .subheadline) }
                        EmpiricalCDFView(plot: panel.plot, inputs: run.inputs, brushing: nil, showAnnotations: false)
                    }
                    ECDFPanelFootnotes(plot: first.plot)
                }
            } else if let plot = EmpiricalCDF(tables: tables) {
                VStack(alignment: .leading, spacing: 10) {
                    ECDFPanelHeader(plot: plot, showTitle: false)
                    EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil, showAnnotations: false)
                    ECDFPanelFootnotes(plot: plot)
                }
            } else { missingOutput }
        case .marginalPlot(let tables):
            if let plot = MarginalPlot(tables: tables) {
                MarginalPlotView(plot: plot, accent: .workspaceAccent, isDocumentImage: isPrinting)
            } else { missingOutput }
        case .binnedScatter(let tables):
            ForEach(BinnedScatterPlot.plots(in: tables), id: \.index) { BinnedScatterPlotView(plot: $0.plot) }
        case .twoVarianceSummary(let summary):
            TwoVarianceSummaryView(summary: summary)
        default: missingOutput
        }
    }

    private var missingOutput: some View {
        Label("Исходный результат недоступен", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
    }

    private func appendOutput(_ selection: Item.Output, runID: UUID) {
        workspace.editReport(report.id) { $0.items.append(.init(.output(runID: runID, selection: selection, caption: ""))) }
    }

    private func moveItem(_ id: UUID, offset: Int) {
        workspace.editReport(report.id) { report in
            guard let index = report.items.firstIndex(where: { $0.id == id }),
                  report.items.indices.contains(index + offset) else { return }
            report.items.swapAt(index, index + offset)
        }
    }

    private func commitText(_ value: String, field: TextFieldKind) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        workspace.editReport(report.id) { report in
            switch field {
            case .title:
                if !text.isEmpty { report.title = text }
            case .text(let id):
                guard !text.isEmpty else { return }
                if let id {
                    guard let index = report.items.firstIndex(where: { $0.id == id }) else { return }
                    report.items[index].content = .text(text)
                } else {
                    report.items.append(.init(.text(text)))
                }
            case .caption(let id):
                guard let index = report.items.firstIndex(where: { $0.id == id }) else { return }
                switch report.items[index].content {
                case .text: return
                case .analysis(let runID, _):
                    report.items[index].content = .analysis(runID: runID, caption: text)
                case .output(let runID, let selection, _):
                    report.items[index].content = .output(runID: runID, selection: selection, caption: text)
                }
            }
        }
    }
}

private struct ReportTextDialog: View {
    let label: String
    @State var value: String
    let apply: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(label).font(.headline)
            TextField(label, text: $value, axis: .vertical)
                .lineLimit(2...8)
                .accessibilityIdentifier("project-report-text")
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }
                Button("Применить") {
                    apply(value)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
