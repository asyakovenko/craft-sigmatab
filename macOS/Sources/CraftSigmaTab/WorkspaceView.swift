import Charts
import PDFKit
import SigmaCore
import SwiftUI

private let accent = Color.workspaceAccent

extension Color {
    static let workspaceAccent = Color(light: Color(red: 0.07, green: 0.37, blue: 0.41),
                                       dark: Color(red: 0.30, green: 0.75, blue: 0.78))

    fileprivate init(light: Color, dark: Color) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

struct WorkspaceView: View {
    private struct AutomaticAlternativeRequest: Identifiable {
        let id: UUID
        let projectID: UUID
    }

    private struct CARTPredictionRequest: Identifiable {
        let id: UUID
        let projectID: UUID
        let command: String
        let title: String
        let inputs: [CARTRegression.PredictionInput]
        let activeSheetID: Int
        let modelIDs: Set<UUID>?
    }

    @AppStorage(WorkspaceToolbar.visibilityKey) private var toolbarVisibility = WorkspaceToolbar.defaultVisibility
    @AppStorage(WorkspaceToolbarLayout.storageKey) private var toolbarData = Data()
    @State private var printRequest: (WorkspacePrintTarget, WorkspacePrintOptions)?
    @State private var cartPrediction: CARTPredictionRequest?
    @State private var automaticAlternative: AutomaticAlternativeRequest?
    @Environment(\.openWindow) private var presentWindow
    @Bindable var workspace: Workspace
    private var toolbarLayout: WorkspaceToolbarLayout { .load(toolbarData) }
    private var toolbarRouter: WorkspaceToolbarRouter { .init(workspace: workspace, openWindow: presentWindow) }

    var body: some View {
        VStack(spacing: 0) {
            analysisToolbars
            if let project = workspace.project {
                VSplitView {
                    worksheetPanes(project)
                        .frame(minHeight: 270, maxHeight: .infinity)
                    if workspace.sessionVisible {
                        SessionConsole(workspace: workspace)
                            .frame(minHeight: 200, idealHeight: 245, maxHeight: 390)
                    }
                }
                if let status = workspace.mcpStatus {
                    Divider()
                    HStack(spacing: 10) {
                        Label("Доступ MCP", systemImage: "key.fill")
                            .foregroundStyle(accent).fontWeight(.medium).fixedSize()
                        Text(verbatim: "«\(status.sheet)»")
                            .lineLimit(1).truncationMode(.middle).help(status.sheet)
                            .frame(minWidth: 118, maxWidth: 200, alignment: .leading)
                        Text(verbatim: status.permissions)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Отозвать доступ", action: workspace.revokeMCPAccess)
                            .controlSize(.small).fixedSize()
                    }
                    .font(.callout)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color(nsColor: .windowBackgroundColor))
                }
            } else {
                welcome
            }
        }
        .disabled(workspace.savingProject)
        .overlay {
            if workspace.savingProject {
                ProgressView("Сохранение проекта…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .tint(accent)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if WorkspaceToolbar.standard.isVisible(in: toolbarVisibility) {
                    let items = toolbarLayout.items(for: .standard)
                    ForEach(items.actions) { action in
                        WorkspaceToolbarButton(action: action, showsLabels: items.showsLabels, router: toolbarRouter)
                    }
                }
            }
        }
        .onChange(of: workspace.selection) { _, selected in
            if case .sheet(let id) = selected { workspace.activeSheetID = id }
            if case .result(let id) = selected,
               let sheetID = workspace.project?.runs.first(where: { $0.id == id })?.worksheetID,
               workspace.project?.workbook.sheets.contains(where: { $0.id == sheetID }) == true {
                workspace.activeSheetID = sheetID
            }
        }
        .sheet(item: $cartPrediction) { request in
            if let project = workspace.project {
                CARTPredictionDialog(title: request.title, inputs: request.inputs, sheets: project.workbook.sheets,
                                     activeSheetID: request.activeSheetID) { sheetID, clauses in
                    guard workspace.projectID == request.projectID, workspace.commitEditing() else { return }
                    workspace.activeSheetID = sheetID
                    workspace.selection = .sheet(sheetID)
                    workspace.runSession(([request.command] + clauses).joined(separator: ";\n  ") + ".",
                                         action: request.title, modelIDs: request.modelIDs)
                }
            }
        }
        .sheet(item: $automaticAlternative) { request in
            if let run = workspace.project?.runs.first(where: { $0.id == request.id }),
               let objectID = run.automaticClassificationAlternativeObjectID ?? run.automaticRegressionObjectID {
                let classification = run.automaticClassificationAlternativeObjectID != nil
                let tables = classification ? run.automaticClassificationAlternativeTables : run.automaticRegressionAlternativeTables
                AutomaticRegressionAlternativeDialog(tables: tables, workspace: workspace, classification: classification) { clauses in
                    guard workspace.projectID == request.projectID, workspace.sessionTask == nil, !workspace.loading,
                          workspace.project?.runs.contains(where: { $0.id == request.id }) == true,
                          workspace.commitEditing() else { return false }
                    if let sheetID = run.worksheetID,
                       workspace.project?.workbook.sheets.contains(where: { $0.id == sheetID }) == true {
                        workspace.activeSheetID = sheetID
                    }
                    guard workspace.activeSheet != nil else { return false }
                    workspace.paneMode = .dataAndOutput
                    let command = classification ? "ACTMODEL" : "ARTMODEL"
                    workspace.runSession((["\(command) \(objectID)"] + clauses).joined(separator: ";\n  ") + ".",
                                         action: "Выбрать альтернативную модель", alternativeSourceID: request.id)
                    return workspace.sessionTask != nil
                }
            }
        }
        .sheet(isPresented: $workspace.showsPrint, onDismiss: printWorkspace) {
            WorkspacePrintDialog(targets: workspace.printTargets,
                                 target: workspace.activeReport != nil ? .projectReport :
                                    workspace.activeDisplay?.isResult == true ? .result : workspace.printTargets.first ?? .history,
                                 options: .init(preferences: workspace.preferences, title: workspace.activeSheet?.name ?? "")) { target, options in
                printRequest = (target, options)
            }
        }
        .sheet(item: $workspace.zoomTarget) { destination in
            WorkspaceZoomDialog(percent: workspace.zoom(for: destination)) { percent in
                workspace.setZoom(percent, for: destination)
            }
        }
        .alert("Данные проекта", isPresented: Binding(get: { workspace.error != nil }, set: {
            if !$0 { workspace.error = nil }
        })) {
            Button("Закрыть", role: .cancel) { workspace.error = nil }
        } message: {
            Text(workspace.error ?? "")
        }
    }

    @ViewBuilder private var analysisToolbars: some View {
        let layout = toolbarLayout
        let builtIn = WorkspaceToolbar.analysisPanels.filter {
            $0.isVisible(in: toolbarVisibility) && !layout.items(for: $0).actions.isEmpty
        }
        let custom = layout.customPanels.filter { $0.isVisible && !$0.items.actions.isEmpty }
        if !builtIn.isEmpty || !custom.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    ForEach(builtIn) { panel in
                        toolbarGroup(panel.title, items: layout.items(for: panel))
                    }
                    ForEach(custom) { panel in
                        toolbarGroup(panel.name, items: panel.items)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .controlSize(.small)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Панели команд")
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private func toolbarGroup(_ title: String, items: WorkspaceToolbarItems) -> some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(.secondary)
            ForEach(items.actions) { action in
                WorkspaceToolbarButton(action: action, showsLabels: items.showsLabels, router: toolbarRouter)
            }
        }
    }

    private func printWorkspace() {
        guard let (target, options) = printRequest, let project = workspace.project else { return }
        printRequest = nil
        do {
            switch target {
            case .worksheet:
                guard let sheet = workspace.activeSheet else { return }
                try WorkspacePrinting.run(WorkspacePrinting.worksheet(sheet, options: options),
                                          title: options.title.isEmpty ? sheet.name : options.title, landscape: true)
            case .result:
                guard let run = workspace.activeOutput else { return }
                try WorkspacePrinting.run(printResultDocument(run, project: project),
                                          title: run.title, landscape: true)
            case .projectReport:
                guard let report = workspace.activeReport else { return }
                try WorkspacePrinting.run(printProjectReportDocument(report, project: project),
                                          title: report.title, landscape: true)
            case .history:
                try WorkspacePrinting.run(WorkspacePrinting.history(project.sessionHistory), title: target.title)
            }
        } catch {
            workspace.error = error.localizedDescription
        }
    }

    @MainActor
    func printResultDocument(_ run: AnalysisRun, project: SigmaProject) throws -> PDFDocument {
        try makeResultView(run, project: project, isPrinting: true).printDocument()
    }

    @MainActor
    func printProjectReportDocument(_ report: SigmaProject.Report, project: SigmaProject) throws -> PDFDocument {
        try projectReport(report, project: project, isPrinting: true).printDocument()
    }

    private func worksheetPanes(_ project: SigmaProject) -> some View {
        HSplitView {
            if workspace.navigatorVisible {
                sidebar(project)
                    .frame(minWidth: 190, idealWidth: 215, maxWidth: 241)
            }
            mainPane(project)
                .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            if workspace.analysisVisible, let sheet = workspace.activeSheet {
                let projectID = workspace.projectID
                AnalysisInspector(workspace: workspace, projectID: projectID, sheet: sheet, brushedRows: workspace.brushedRows(for: sheet),
                                  analysisRequest: $workspace.analysisRequest) { run in
                    guard workspace.projectID == projectID else { return }
                    workspace.addResult(run)
                } onWorksheetCommand: { command, action in
                    guard workspace.projectID == projectID, workspace.sessionTask == nil else { return }
                    workspace.runSession(command, action: action)
                    workspace.sessionVisible = true
                } onStorePairs: { title, columns, destination, ids in
                    guard workspace.projectID == projectID else { return }
                    storePairs(title: title, columns: columns, destination: destination, ids: ids, from: sheet)
                } onRunBoxCox: { report, storage in
                    guard workspace.projectID == projectID else { return }
                    workspace.addBoxCoxTimeSeries(report, storage: storage)
                } onStoreRareEvent: { report, columns in
                    guard workspace.projectID == projectID else { return }
                    try workspace.storeRareEventResult(report, columns: columns)
                } onCreateGageWorksheet: { study, form in
                    guard workspace.projectID == projectID, workspace.commitEditing(), let source = workspace.activeSheet else { return }
                    do {
                        let plan = try form.plan(study: study, in: source)
                        workspace.saveResultSheet(study.title, try plan.worksheetColumns())
                    } catch { workspace.error = error.localizedDescription }
                } onCreateFactorial: { form in
                    guard workspace.projectID == projectID, workspace.commitEditing(), let source = workspace.activeSheet else { return }
                    do {
                        let plan = try form.plan()
                        saveFactorialPlan(store: { try plan.store(in: &$0, worksheetID: source.id) },
                                          report: { plan.report(in: $0, brief: 4, stored: true) })
                    } catch { workspace.error = error.localizedDescription }
                } onCreateGeneralFactorial: { form in
                    guard workspace.projectID == projectID, workspace.commitEditing(), let source = workspace.activeSheet else { return }
                    do {
                        let plan = try form.plan()
                        saveFactorialPlan(store: { try plan.store(in: &$0, worksheetID: source.id) },
                                          report: { plan.report(in: $0, brief: 3, stored: true) })
                    } catch { workspace.error = error.localizedDescription }
                } onCreateResponseSurface: { form in
                    guard workspace.projectID == projectID, workspace.commitEditing(), let source = workspace.activeSheet else { return }
                    do {
                        let plan = try form.plan()
                        let title = form.kind == .definitiveScreening ? plan.title : ResponseSurfaceDesign.title
                        saveFactorialPlan(title: title, store: { try plan.store(in: &$0, worksheetID: source.id) },
                                          report: { plan.report(in: $0) })
                    } catch { workspace.error = error.localizedDescription }
                }
                .id("\(workspace.projectID)-\(sheet.id)")
                .frame(minWidth: 268, idealWidth: 292, maxWidth: 312, maxHeight: .infinity)
            }
        }
    }

    private func saveFactorialPlan(title: String = "Создать факторный план", store: (inout Workbook) throws -> Int,
                                   report: (Worksheet) -> AnalysisRun) {
        var saved: Int?
        workspace.changeWorkbook(title) { book in
            let id = try store(&book)
            saved = id
            return id
        }
        if let design = workspace.project?.workbook.sheets.first(where: { $0.id == saved }) {
            workspace.addResult(report(design))
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text("Craft SigmaTab")
                .font(.system(size: 40, weight: .semibold))
                .tracking(-1.8)
                .accessibilityAddTraits(.isHeader)
            Text("Откройте данные или создайте лист,\nчтобы запустить расчёт.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize()
            HStack(spacing: 12) {
                Button("Открыть файл…", action: workspace.chooseFile)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                Button("Новый проект", action: workspace.newProject)
                    .buttonStyle(.bordered)
                Button("Открыть пример", action: workspace.openDemo)
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .disabled(workspace.loading)
            if workspace.loading { ProgressView("Чтение файла…").controlSize(.small) }
        }
        .padding(38)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func sidebar(_ project: SigmaProject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "square.stack").foregroundStyle(accent).accessibilityHidden(true)
                Text(project.workbook.name)
                    .font(.headline)
                    .lineLimit(1)
                    .help(project.workbook.name)
                if workspace.dirty {
                    Circle().fill(accent).frame(width: 6, height: 6)
                        .accessibilityLabel("Несохранённые изменения")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)

            ScrollViewReader { proxy in
                List(selection: $workspace.selection) {
                    Section("Листы") {
                        ForEach(project.workbook.sheets) { sheet in
                            Button {
                                workspace.selection = .sheet(sheet.id)
                            } label: {
                                Label(sheet.name, systemImage: "tablecells")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .tag(Destination.sheet(sheet.id)).id(Destination.sheet(sheet.id))
                            .help(sheet.name)
                        }
                    }
                    Section("Результаты") {
                        if project.runs.isEmpty {
                            Text("Здесь появятся расчёты")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        }
                        ForEach(project.runs) { run in
                            Button {
                                workspace.selection = .result(run.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Label(run.title, systemImage: project.isOutdated(run) ? "clock.arrow.circlepath" :
                                            ((run.controlCharts != nil || run.dispersionDiagnostic != nil || run.regression != nil || run.storedLinearRegression != nil || run.binaryLogistic != nil || run.poissonRegression != nil || run.storedGeneralizedModel != nil || run.oneWayANOVA != nil || run.fullyNestedANOVA != nil || run.mixedEffects != nil || run.principalComponents != nil || run.factorAnalysis != nil || run.clustering != nil || run.kMeans != nil || run.discriminant != nil || run.itemAnalysis != nil || run.correspondence != nil || run.multipleCorrespondence != nil || run.seriesCorrelations != nil || run.movingAverage != nil || run.singleExponential != nil || run.doubleExponential != nil || run.holtWinters != nil || run.arima != nil || run.trendAnalysis != nil || run.decomposition != nil || run.timeSeriesPlot != nil || run.surfacePlot != nil || run.responseOptimization != nil) ? "chart.xyaxis.line" : (run.histogram.isEmpty ? "function" : "chart.bar")))
                                        .lineLimit(run.normalCapability == nil ? 1 : 2)
                                        .fixedSize(horizontal: false, vertical: run.normalCapability != nil)
                                    let discriminantMethod = run.discriminant.map { $0.method == .linear ? "Линейная" : "Квадратичная" }
                                    let itemScale = run.itemAnalysis.map { $0.standardized ? "Стандартизованные пункты" : "Исходные пункты" }
                                    let method = discriminantMethod ?? itemScale ?? run.binaryLogistic?.model.link.rawValue ?? run.poissonRegression?.model.link.rawValue
                                    Text(([method].compactMap { $0 } + run.inputs).joined(separator: " · "))
                                        .lineLimit(1)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .tag(Destination.result(run.id)).id(Destination.result(run.id))
                            .draggable(ReportAnalysisReference(projectID: workspace.projectID, runID: run.id))
                            .contextMenu {
                                Button("Открыть рядом") {
                                    workspace.openBeside(run.id)
                                }
                                .disabled(project.runs.count < 2 || workspace.activeOutput?.id == run.id)
                                Menu("Добавить в отчёт") {
                                    Button("Новый отчёт") { workspace.addReport(with: run.id) }
                                    ForEach(project.reports) { report in
                                        Button(report.title) {
                                            guard workspace.commitEditing() else { return }
                                            workspace.editReport(report.id, select: true) {
                                                $0.items.append(.init(.analysis(runID: run.id, caption: "")))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if !project.reports.isEmpty {
                        Section("Отчёты") {
                            ForEach(project.reports) { report in
                                Button { workspace.openReport(report.id) } label: {
                                    Label(report.title, systemImage: "doc.text")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .tag(Destination.report(report.id)).id(Destination.report(report.id))
                                .contextMenu {
                                    Button("Удалить отчёт", role: .destructive) { workspace.deleteReport(report.id) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: workspace.selection, initial: true) { _, destination in
                    if let destination { proxy.scrollTo(destination) }
                }
            }
            // Rebuild the outline when a sheet and its result can enter separate sections together.
            .id(project.workbook.sheets.map(\.id))

            if workspace.loading && !workspace.savingProject {
                ProgressView("Чтение файла…").controlSize(.small).padding()
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func mainPane(_ project: SigmaProject) -> some View {
        let hasOutputSelection = if case .result = workspace.selection { true } else { false }
        let showsOutput = workspace.paneMode == .outputOnly || hasOutputSelection || workspace.comparedOutput != nil
        if workspace.paneMode != .dataOnly, let report = workspace.activeReport {
            if workspace.paneMode == .dataAndOutput, let sheet = workspace.activeSheet {
                VSplitView {
                    projectReport(report, project: project)
                        .frame(minHeight: 175, maxHeight: .infinity)
                    dataPane(sheet, project: project)
                        .frame(minHeight: 175, idealHeight: 250, maxHeight: .infinity)
                }
            } else {
                projectReport(report, project: project)
            }
        } else if workspace.paneMode != .dataOnly, showsOutput {
            if let run = workspace.activeOutput {
                let source = project.workbook.sheets.first(where: { $0.id == run.worksheetID })
                if workspace.paneMode == .dataAndOutput, let sheet = workspace.activeSheet ?? source {
                    let attributeReport = run.controlCharts?.contains { $0.kind.attributeCommand != nil } == true
                    let command = run.minitabCommandLines?.first?.split(whereSeparator: \.isWhitespace).first?.uppercased()
                    let timeSeriesPlot = run.timeSeriesPlot?.supportsBrushing == true
                        || run.minitabGraphs?.contains { $0.timeSeries?.sourceRows != nil } == true
                    let dotPlot = run.minitabTables?.contains(where: DotPlot.isDotTable) == true
                    let ecdfPlot = run.minitabTables?.contains(where: EmpiricalCDF.isPlotTable) == true
                    let probabilityPlot = run.minitabTables?.contains(where: GroupedProbabilityPlot.isPlotTable) == true
                    let variabilityPlot = run.minitabTables?.contains(where: VariabilityChart.isInternalTable) == true
                    let symmetryPlot = run.minitabTables?.contains { $0.section == SymmetryPlot.pointsSection } == true
                    let gageRunChart = run.gageRunChart != nil
                    let individualPlot = run.minitabGraphs?.contains { graph in
                        graph.individualValuePlots?.contains { plot in
                            plot.showsIndividualSymbols != false && plot.panels.contains { panel in
                                panel.groups.contains { $0.sourceRows?.isEmpty == false }
                            }
                        } == true
                    } == true
                    let basicChart = !run.histogram.isEmpty
                        || run.minitabGraphs?.contains { $0.boxplots?.isEmpty == false } == true
                        || run.minitabTables?.contains(where: MarginalPlot.isPlotTable) == true
                    let largePlot = dotPlot || ecdfPlot || probabilityPlot || variabilityPlot || symmetryPlot || gageRunChart || individualPlot || (command.map {
                        ["PLTX", "SURF", "SURFACEPLOT", "MSURFACE", "RMCONTOUR", "MOVERCONT", "MAIN", "INTERACT", "FFCUBE", "MFFCUBE", "TOST"].contains($0)
                    } ?? false)
                    let mixturePlot = run.minitabTables?.contains {
                        $0.section == MixtureTrace.curveSection || $0.section == MixtureGrid.settingsSection
                    } == true
                    let comparison = workspace.comparedOutput != nil
                    let heights: (minimum: CGFloat, ideal: CGFloat?) = if mixturePlot || timeSeriesPlot {
                        (550, 580)
                    } else if basicChart {
                        (450, 490)
                    } else if largePlot {
                        (390, 430)
                    } else if comparison || attributeReport {
                        (comparison ? 380 : 335, 400)
                    } else {
                        (150, nil)
                    }
                    VSplitView {
                        outputPane(run, project: project)
                            .frame(minHeight: heights.minimum, idealHeight: heights.ideal, maxHeight: .infinity)
                        dataPane(sheet, project: project)
                            .frame(minHeight: 175, idealHeight: 250, maxHeight: .infinity)
                    }
                } else {
                    outputPane(run, project: project)
                }
            } else {
                ContentUnavailableView("Нет результатов", systemImage: "chart.bar")
            }
        } else if let sheet = workspace.activeSheet {
            dataPane(sheet, project: project)
        } else {
            ContentUnavailableView("Нет листов", systemImage: "tablecells")
        }
    }

    private func dataPane(_ sheet: Worksheet, project: SigmaProject) -> some View {
        WorksheetEditor(workspace: workspace, sheet: sheet, unhandled: project.workbook.unhandled)
            .id("\(workspace.projectID)-\(sheet.id)")
    }

    private func projectReport(_ report: SigmaProject.Report, project: SigmaProject, isPrinting: Bool = false)
        -> ProjectReportView<AnyView> {
        ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: isPrinting,
                          analysisPDF: { run in try printResultDocument(run, project: project) },
                          binnedParts: { run, panels in
                              makeResultView(run, project: project, isPrinting: true).binnedParts(panels)
                          }) { run in
            AnyView(makeResultView(run, project: project, isPrinting: true).reportContent)
        }
    }

    @ViewBuilder
    private func outputPane(_ run: AnalysisRun, project: SigmaProject) -> some View {
        if let second = workspace.comparedOutput {
            let activeOnRight = workspace.activeOutputOnRight
            HSplitView {
                outputGroup(activeOnRight ? second : run, project: project, active: !activeOnRight)
                outputGroup(activeOnRight ? run : second, project: project, active: activeOnRight)
            }
        } else {
            resultPane(run, project: project)
        }
    }

    private func outputGroup(_ run: AnalysisRun, project: SigmaProject, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard workspace.commitEditing() else { return }
                workspace.selection = .result(run.id)
            } label: {
                Label(run.title, systemImage: active ? "circle.inset.filled" : "circle")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(active ? accent : .secondary)
            .accessibilityLabel("Активировать «\(run.title)»")
            .accessibilityAddTraits(active ? .isSelected : [])
            Divider()
            resultPane(run, project: project)
        }
        .frame(minWidth: 265, maxWidth: .infinity, maxHeight: .infinity)
    }

    private func resultPane(_ run: AnalysisRun, project: SigmaProject) -> some View {
        makeResultView(run, project: project)
            .id(run.id)
    }

    private func makeResultView(_ run: AnalysisRun, project: SigmaProject, isPrinting: Bool = false) -> ResultView {
        let source = project.workbook.sheets.first(where: { $0.id == run.worksheetID })
        let optimizerModels = project.runs.reversed().filter {
            $0.worksheetID == run.worksheetID && !project.isOutdated($0)
        }.compactMap(optimizationModel)
        let projectID = workspace.projectID
        let savedOptimizerModel = isPrinting ? nil : PredictiveResponseOptimizer.savedModelReference(for: run, in: project)
        let diagramOptimizer = !isPrinting && run.title == PredictiveModelDiagram.title && !project.isOutdated(run)
        return ResultView(run: run, source: source, outdated: project.isOutdated(run), sheets: project.workbook.sheets,
                   optimizerModels: optimizerModels,
                   predictiveProfile: project.isOutdated(run) ? nil : run.predictiveOptimization.flatMap { try? $0.presentation(in: project) },
                   savePredictiveSettings: !isPrinting && run.predictiveOptimization != nil ? { settings, onlyIfBetter in
                       guard workspace.projectID == projectID else { throw SigmaError.invalid("Проект профиля изменился.") }
                       if onlyIfBetter, workspace.project?.runs.first(where: { $0.id == run.id }) != run { return nil }
                       return try workspace.savePredictiveSettings(settings, runID: run.id, onlyIfBetter: onlyIfBetter)
                   } : nil,
                   predictFromProfile: !isPrinting && run.predictiveOptimization != nil ? { settings in
                       guard workspace.projectID == projectID else { throw SigmaError.invalid("Проект профиля изменился.") }
                       try workspace.predictOptimizerSettings(settings, runID: run.id)
                   } : nil,
                   predictiveOptimizerAction: diagramOptimizer || savedOptimizerModel != nil ?
                       PredictiveOptimizerAction(title: diagramOptimizer ? "Оптимизировать отклики…" : "Оптимизировать отклик…", prepare: {
                           guard workspace.projectID == projectID, let current = workspace.project else {
                               throw SigmaError.invalid("Проект отчёта изменился.")
                           }
                           return try PredictiveResponseOptimizer.form(for: run, in: current)
                       }, run: { command in
                           guard workspace.commitEditing(), workspace.projectID == projectID, let current = workspace.project,
                                 current.runs.contains(run), !current.isOutdated(run), let sheetID = run.worksheetID,
                                 !workspace.loading, workspace.sessionTask == nil else {
                               throw SigmaError.invalid("Исходный лист или отчёт изменились. Откройте параметры заново.")
                           }
                           if let savedOptimizerModel,
                              PredictiveResponseOptimizer.savedModelReference(for: run, in: current) != savedOptimizerModel {
                               throw SigmaError.invalid("Сохранённая модель изменилась. Откройте параметры заново.")
                           }
                           workspace.activeSheetID = sheetID
                           workspace.runSession(command, action: PredictiveResponseOptimizer.title,
                                                modelIDs: savedOptimizerModel == nil ? nil : [run.id])
                       }) : nil,
                   addResult: workspace.addResult,
                   addSheet: workspace.saveResultSheet, storePrediction: workspace.storePrediction,
                   storeAnalysisColumns: { columns in storeAnalysisColumns(columns, run: run) },
                   storeAnalysisMatrix: { columns, id in storeAnalysisColumns(columns, run: run, matrixID: id) },
                   chooseARIMA: { choice in chooseARIMA(choice, from: run) },
                   chooseCART: { offset in
                       guard workspace.projectID == projectID, let objectID = run.cartObjectID else { return }
                       let command = run.isCARTClassification ? "IECTREE" : "IERTREE"
                       workspace.runSession("\(command) \(objectID) \(offset).", action: "Выбрать дерево CART", modelIDs: [run.id])
                   },
                   chooseAlternativeModel: { number in
                       guard workspace.projectID == projectID, workspace.sessionTask == nil else { return }
                       if let objectID = run.marsObjectID {
                           workspace.runSession("SAMARS \(objectID) \(number).", action: "Выбрать модель MARS", modelIDs: [run.id])
                       } else if let objectID = run.treeNetClassificationObjectID ?? run.treeNetRegressionObjectID {
                           let command = run.treeNetClassificationObjectID == nil ? "BRTMODEL" : "BCTMODEL"
                           workspace.runSession("\(command) \(objectID);\n  PEMODEL \(number).",
                                                action: "Выбрать модель TreeNet", alternativeSourceID: run.id)
                       }
                   },
                   chooseAutomaticAlternative: run.hasAutomaticRegressionAlternatives || run.automaticClassificationAlternativeObjectID != nil ? {
                       guard workspace.projectID == projectID, workspace.sessionTask == nil else { return }
                       automaticAlternative = .init(id: run.id, projectID: projectID)
                   } : nil,
                   tuneTreeNetModel: { settings in
                       guard workspace.projectID == projectID, workspace.sessionTask == nil,
                             let objectID = run.treeNetClassificationObjectID ?? run.treeNetRegressionObjectID else { return }
                       let command = run.treeNetClassificationObjectID == nil ? "BRTMODEL" : "BCTMODEL"
                       workspace.runSession("\(command) \(objectID);\n  " + settings.joined(separator: ";\n  ") + ".",
                                            action: "Подобрать гиперпараметры TreeNet", alternativeSourceID: run.id)
                   },
                   predictTree: treePredictionAction(run, project: project),
                   addTreeNetPartialDependence: treeNetPartialDependenceAction(run, source: source, project: project),
                   editFishbone: { commands, snapshot, sheet in
                       guard workspace.projectID == projectID else {
                           throw SigmaError.invalid("Проект диаграммы изменился.")
                       }
                       try workspace.editFishbone(snapshot, commands: commands, source: sheet)
                   },
                   annotateFishbone: { ellipses in
                       guard workspace.projectID == projectID else { return }
                       do { try workspace.annotateFishbone(run, ellipses: ellipses) }
                       catch { workspace.error = error.localizedDescription }
                   },
                   fitScreeningModel: {
                       guard let source, workspace.commitEditing() else { return }
                       workspace.activeSheetID = source.id
                       workspace.selection = .sheet(source.id)
                       if source.factorialLayout?.assistantObjective != nil {
                           presentWindow(id: "assistant-doe-analysis")
                       } else {
                           workspace.analysisRequest = WorkspaceAnalysisRequest(sheetID: source.id, method: .definitiveScreening)
                           workspace.analysisVisible = true
                       }
                   }, backToSheet: {
            guard let source, workspace.commitEditing() else { return }
            if workspace.paneMode == .outputOnly { workspace.paneMode = .dataAndOutput }
            workspace.selection = .sheet(source.id)
        }, brushing: isPrinting ? nil : graphBrushing(run, source: source, project: project),
                   fittedHistogramBars: { index, fallback in
                       Binding(get: { workspace.fittedHistogramBars(run: run, index: index, fallback: fallback) },
                               set: { workspace.setFittedHistogramBars($0, run: run, index: index, projectID: projectID) })
                   },
                   parallelHighlight: { index in
                       Binding(get: { workspace.parallelHighlight(run: run, index: index) },
                               set: { workspace.setParallelHighlight($0, run: run, index: index, projectID: projectID) })
                   },
                   timeSeriesCursor: { facet, indices in
                       Binding(get: { workspace.timeSeriesCursor(run: run, facet: facet, indices: indices) },
                               set: { workspace.setTimeSeriesCursor($0, run: run, facet: facet, indices: indices, projectID: projectID) })
                   },
                   zoom: workspace.zoom(for: .result(run.id)), isPrinting: isPrinting)
    }

    private func graphBrushing(_ run: AnalysisRun, source: Worksheet?, project: SigmaProject) -> GraphBrushing? {
        guard let source, !project.isOutdated(run) else { return nil }
        let id = workspace.projectID
        return .init(rows: workspace.brushedRows(for: source), update: { rows, add in
            guard workspace.projectID == id else { return }
            workspace.brushRows(rows, of: source, add: add)
        }, storeIndicator: {
            guard workspace.projectID == id, let sheet = workspace.project?.workbook.sheets.first(where: { $0.id == source.id }) else { return }
            let rows = workspace.brushedRows(for: sheet)
            guard !rows.isEmpty else { return }
            let values: [Cell] = (1...sheet.rowCount).map { .number(rows.contains($0) ? 1 : 0) }
            storeAnalysisColumns([Column(id: "", name: "Выделение на графике", kind: .numeric, values: values)], run: run)
        }, subset: { include in
            guard workspace.projectID == id, workspace.sessionTask == nil, workspace.commitEditing() else { return }
            workspace.activeSheetID = source.id
            workspace.runSession("SUBSET;\n  \(include ? "INCLUDE" : "EXCLUDE");\n  BRUSHED.", action: "Отбор строк по графику")
        })
    }

    private func treeNetPartialDependenceAction(_ run: AnalysisRun, source: Worksheet?,
                                                project: SigmaProject) -> ((TreeNetPartialDependenceDialog.Request) -> Void)? {
        guard let source, !project.isOutdated(run), !run.treeNetPartialDependenceColumns.isEmpty else { return nil }
        let projectID = workspace.projectID
        return { request in
            guard workspace.projectID == projectID, workspace.commitEditing(),
                  workspace.project?.isOutdated(run) == false else { return }
            Task {
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        if let second = request.y {
                            return try TreeNetRegression.pairedDependence(of: run, xID: request.x, yID: second, in: source,
                                                                          centered: request.centered, styles: request.display.styles)
                        }
                        return try TreeNetRegression.partialDependence(of: run, predictorID: request.x, in: source,
                                                                       centered: request.centered)
                    }.value
                    if workspace.projectID == projectID { workspace.addResult(result) }
                } catch {
                    if workspace.projectID == projectID { workspace.error = error.localizedDescription }
                }
            }
        }
    }

    private func treePredictionAction(_ run: AnalysisRun, project: SigmaProject) -> (() -> Void)? {
        guard let sheetID = workspace.activeSheetID ?? project.workbook.sheets.first?.id else { return nil }
        if let prediction = run.automaticClassificationPrediction {
            let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                                command: prediction.command, title: "Прогноз двоичного отклика",
                                                inputs: prediction.inputs, activeSheetID: sheetID, modelIDs: [run.id])
            return { cartPrediction = request }
        }
        if let objectID = run.automaticRegressionObjectID ?? run.multipleRegressionObjectID,
           let inputs = run.automaticRegressionPredictionInputs {
            let command = run.multipleRegressionObjectID == nil ? "ARTPREDICT" : "MRPREDICT"
            let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                                command: "\(command) \(objectID)", title: "Прогноз модели",
                                                inputs: inputs, activeSheetID: sheetID, modelIDs: [run.id])
            return { cartPrediction = request }
        }
        if let objectID = run.marsPredictionObjectID {
            let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                                command: "MSPREDICT \(objectID)", title: "Прогноз MARS",
                                                inputs: run.marsPredictionInputs, activeSheetID: sheetID,
                                                modelIDs: [run.id])
            return { cartPrediction = request }
        }
        if let objectID = run.treeNetClassificationObjectID {
            let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                                command: "BCPREDICT \(objectID)", title: "Прогноз · " + TreeNetClassification.menuTitle,
                                                inputs: run.treeNetClassificationPredictionInputs, activeSheetID: sheetID, modelIDs: [run.id])
            return { cartPrediction = request }
        }
        if let objectID = run.randomForestClassificationObjectID {
            let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                                command: "RCPREDICT \(objectID)", title: "Прогноз · " + RandomForestClassification.menuTitle,
                                                inputs: run.randomForestClassificationPredictionInputs, activeSheetID: sheetID, modelIDs: [run.id])
            return { cartPrediction = request }
        }
        if let objectID = run.randomForestRegressionObjectID {
            let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                                command: "RRPREDICT \(objectID)", title: "Прогноз · " + RandomForestRegression.menuTitle,
                                                inputs: run.randomForestRegressionPredictionInputs, activeSheetID: sheetID, modelIDs: [run.id])
            return { cartPrediction = request }
        }
        if let objectID = run.treeNetRegressionObjectID {
            let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                                command: "BRPREDICT \(objectID)", title: "Прогноз · " + TreeNetRegression.menuTitle,
                                                inputs: run.treeNetPredictionInputs, activeSheetID: sheetID, modelIDs: [run.id])
            return { cartPrediction = request }
        }
        guard let reference = run.cartPredictionReference,
              let original = project.runs.first(where: {
                  $0.cartObjectID == reference.objectID && $0.isCARTClassification == run.isCARTClassification
              }) else { return nil }
        let matching = project.runs.filter {
            $0.cartPredictionReference?.objectID == reference.objectID
                && $0.cartPredictionReference?.offset == reference.offset
                && $0.isCARTClassification == run.isCARTClassification
        }
        guard let index = matching.firstIndex(where: { $0.id == run.id }) else { return nil }
        let command = run.isCARTClassification ? "CTPREDICT" : "RTPREDICT"
        let request = CARTPredictionRequest(id: run.id, projectID: workspace.projectID,
                                            command: "\(command) \(reference.objectID) \(reference.offset) \(index + 1)",
                                            title: "Прогноз по дереву CART", inputs: original.cartPredictionInputs,
                                            activeSheetID: sheetID, modelIDs: nil)
        return { cartPrediction = request }
    }

    private func storeAnalysisColumns(_ columns: [Column], run: AnalysisRun, matrixID: Int? = nil) {
        let count = workspace.activeSheet?.columns.count ?? 0
        workspace.changeWorkbook("Записать результаты на лист") { workbook in
            guard let id = run.worksheetID, var sheet = workbook.sheets.first(where: { $0.id == id }),
                  sheet.dataRevision == run.worksheetRevision else {
                throw SigmaError.invalid("Данные исходного листа изменились. Запустите расчёт ещё раз.")
            }
            if let matrixID { try sheet.storeMatrix(columns, id: matrixID) }
            else { try sheet.storeAnalysisColumns(columns) }
            try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true,
                                      preservingRevisionWhenPadding: run.correspondence != nil || run.multipleCorrespondence != nil || run.seriesCorrelations != nil || run.movingAverage != nil || run.singleExponential != nil || run.doubleExponential != nil || run.holtWinters != nil || run.arima != nil || run.trendAnalysis != nil || run.decomposition != nil || run.boxCoxTimeSeries != nil || run.probit != nil || run.lifeRegression != nil || run.coxRegression != nil)
            return id
        }
        if let sheet = workspace.activeSheet, sheet.id == run.worksheetID,
           sheet.columns.count > count, let last = sheet.columns.last?.id {
            workspace.columnToReveal = (sheet.id, last)
        }
    }

    private func chooseARIMA(_ outcome: AutomaticARIMA.Outcome, from run: AnalysisRun) {
        guard let source = workspace.project?.workbook.sheets.first(where: { $0.id == run.worksheetID }),
              source.dataRevision == run.worksheetRevision else {
            workspace.error = "Данные исходного листа изменились. Повторите подбор модели."
            return
        }
        let outputs = outcome.alternativeColumns(run.automaticARIMA?.destinations ?? [], in: source)
        if !outputs.isEmpty {
            var saved = false
            workspace.changeWorkbook("Записать результаты альтернативной модели") { workbook in
                var sheet = source
                try sheet.storeNumericColumns(outputs)
                try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true)
                saved = true
                return sheet.id
            }
            guard saved else { return }
        }
        workspace.addResult(outcome.report(in: source))
    }

    private func storePairs(title: String, columns: [Column], destination: PairwiseDestination,
                            ids: [String], from source: Worksheet) {
        guard let sheet = workspace.project?.workbook.sheets.first(where: { $0.id == source.id }),
              sheet.dataRevision == source.dataRevision else {
            workspace.error = "Данные исходного листа изменились. Запустите расчёт ещё раз."
            return
        }
        if destination == .newSheet {
            workspace.saveResultSheet(title, columns)
            return
        }
        if destination == .replace {
            let occupied = sheet.columns.filter { column in
                ids.contains(column.id) && column.values.contains { $0 != .missing }
            }
            if !occupied.isEmpty {
                let alert = NSAlert()
                alert.messageText = "Заменить данные в выбранных столбцах?"
                alert.informativeText = occupied.map { "\($0.id) \($0.name)" }.joined(separator: ", ")
                alert.addButton(withTitle: "Заменить")
                alert.addButton(withTitle: "Отмена")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
        }
        workspace.editSheet(source.id, action: title) { sheet in
            guard sheet.dataRevision == source.dataRevision else {
                throw SigmaError.invalid("Данные исходного листа изменились. Запустите расчёт ещё раз.")
            }
            try sheet.storeAnalysisColumns(columns, replacing: destination == .replace ? ids : nil)
        }
        guard let updated = workspace.activeSheet, updated.id == sheet.id, updated.dataRevision != sheet.dataRevision else {
            return
        }
        let target = destination == .append ? updated.columns.last?.id : ids.first
        if let target { workspace.columnToReveal = (sheet.id, target) }
    }
}

struct GraphBuilderPreview: View {
    let report: AnalysisRun
    var isThumbnail = false

    var body: some View {
        ResultView(run: report, source: nil, outdated: false, sheets: [], optimizerModels: [],
                   addResult: { _ in }, addSheet: { _, _ in }, storePrediction: { _, _ in },
                   storeAnalysisColumns: { _ in }, storeAnalysisMatrix: { _, _ in }, chooseARIMA: { _ in },
                   editFishbone: { _, _, _ in }, annotateFishbone: { _ in }, fitScreeningModel: {},
                   backToSheet: {}, isGraphPreview: true)
        .allowsHitTesting(!isThumbnail)
    }
}

private struct ResultView: View {
    // Defer each section's view builder so the parent does not build the whole
    // report as one large value on the main thread's stack.
    private struct Section<Content: View>: View {
        let content: () -> Content
        var body: some View { content() }
    }

    @State private var showsExperimentChecklist = false
    private struct FishboneEdit: Identifiable {
        let id = UUID()
        let options: Fishbone.Options
        let report: AnalysisRun
        let source: Worksheet
    }

    @State private var fishboneEdit: FishboneEdit?
    @State private var fishboneIssue: String?
    @State private var printError: String?
    @State private var selectsTreeNetPredictor = false
    @State private var selectsTreeNetPair = false
    @State private var tunesTreeNet = false
    let run: AnalysisRun
    let source: Worksheet?
    let outdated: Bool
    let sheets: [Worksheet]
    let optimizerModels: [LinearRegressionModel]
    var predictiveProfile: PredictiveResponseOptimizer.Profile.Presentation? = nil
    var savePredictiveSettings: (([Cell], Bool) throws -> Int?)? = nil
    var predictFromProfile: (([Cell]) throws -> Void)? = nil
    var predictiveOptimizerAction: PredictiveOptimizerAction? = nil
    let addResult: (AnalysisRun) -> Void
    let addSheet: (String, [Column]) -> Void
    let storePrediction: (GeneralizedPredictionBatch, Set<GeneralizedPredictionBatch.Statistic>) -> Void
    let storeAnalysisColumns: ([Column]) -> Void
    let storeAnalysisMatrix: ([Column], Int) -> Void
    let chooseARIMA: (AutomaticARIMA.Outcome) -> Void
    var chooseCART: ((Int) -> Void)? = nil
    var chooseAlternativeModel: ((Int) -> Void)? = nil
    var chooseAutomaticAlternative: (() -> Void)? = nil
    var tuneTreeNetModel: (([String]) -> Void)? = nil
    var predictTree: (() -> Void)? = nil
    var addTreeNetPartialDependence: ((TreeNetPartialDependenceDialog.Request) -> Void)? = nil
    let editFishbone: ([String], AnalysisRun, Worksheet) throws -> Void
    let annotateFishbone: ([Fishbone.Ellipse]) -> Void
    let fitScreeningModel: () -> Void
    let backToSheet: () -> Void
    var brushing: GraphBrushing? = nil
    var fittedHistogramBars: ((Int, Bool) -> Binding<Bool>)? = nil
    var parallelHighlight: ((Int) -> Binding<Int?>)? = nil
    var timeSeriesCursor: ((Int, [Int]) -> Binding<Int?>)? = nil
    var isGraphPreview = false
    var zoom = 100
    var isPrinting = false

    var body: some View {
        WorkspaceZoomScrollView(zoom: zoom) { reportContent }
            .background(Color(nsColor: .windowBackgroundColor))
    }

    private var regressionView: RegressionResultView? {
        guard let regression = run.regression, run.generalLinearTablesOnly != true else { return nil }
        return RegressionResultView(result: regression, source: run, addResult: addResult, tint: accent)
    }

    var reportContent: some View {
        let verb = run.minitabCommandLines?.first?.prefix(while: \.isLetter).uppercased() ?? ""
        let isFishbone = verb.count >= 4 && "FISHBONE".hasPrefix(verb)
        let isGraphicalSummary = run.minitabTables?.contains { $0.section == GraphicalSummary.boxTitle } == true
        return VStack(alignment: .leading, spacing: 20) {
            reportPrefix
            Section { storedGraphsAndTables }
            if !isGraphPreview { Section { metrics } }
        }
            .frame(maxWidth: (isFishbone || isGraphicalSummary) ? .infinity : (run.title != BestSubsetsRegression.title && run.fittedLine == nil && run.regression == nil && run.binaryLogistic == nil && run.poissonRegression == nil && run.storedGeneralizedModel == nil && run.oneWayANOVA == nil && run.fullyNestedANOVA == nil &&
                   run.mixedEffects == nil && run.mixedPrediction == nil && run.friedman == nil && run.gageRR == nil && run.expandedGage == nil && run.emp == nil && run.typeOneGage == nil && run.gageLinearity == nil && run.gageRunChart == nil && run.attributeGage == nil && run.attributeAgreement == nil &&
                   run.moodMedian == nil && run.generalizedPrediction == nil && run.principalComponents == nil && run.factorAnalysis == nil && run.clustering == nil && run.kMeans == nil && run.discriminant == nil && run.itemAnalysis == nil && run.correspondence == nil && run.multipleCorrespondence == nil && run.seriesCorrelations == nil && run.movingAverage == nil && run.singleExponential == nil && run.doubleExponential == nil && run.holtWinters == nil && run.arima == nil && run.trendAnalysis == nil && run.decomposition == nil && run.timeSeriesPlot == nil ? 660 : 840), alignment: .leading)
            .padding(isPrinting ? [.horizontal, .top] : .all, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var reportPrefix: some View {
        reportHeading
        if let charts = run.controlCharts {
            ForEach(charts) { series in controlChart(series) }
        }
        analysisSections
    }

    @ViewBuilder
    private var reportHeading: some View {
        if !isGraphPreview { Section { header } }
        if !isGraphPreview, let predictiveOptimizerAction { Section { predictiveOptimizerAction } }
    }

    @ViewBuilder
    private var analysisSections: some View {
        Section { capabilityAndGageResults }
        Section { reliabilityAndExperimentResults }
        Section { distributionAndComparisonResults }
        Section { timeSeriesResults }
        Section { multivariateResults }
        Section { regressionResults }
        if !isPrinting {
            Section { experimentActions }
            Section { cartActions }
        }
    }

    func binnedParts(_ panels: [BinnedScatterPlot]) -> [WorkspacePrinting.ReportPart] {
        var parts: [WorkspacePrinting.ReportPart] = [
            .view(AnyView(VStack(alignment: .leading, spacing: 2) { header }), keepTogether: false)
        ]
        for panel in panels {
            parts.append(.view(AnyView(BinnedScatterPlotView(plot: panel)), keepTogether: true))
        }
        return parts
    }

    @MainActor
    func printDocument() throws -> PDFDocument {
        if run.minitabCommandLines?.first?.uppercased().hasPrefix("DPLOT") == true,
           run.minitabGraphs?.isEmpty != false, let tables = run.minitabTables,
           let plot = ProbabilityDistributionPlot(tables: tables) {
            var parts: [WorkspacePrinting.ReportPart] = [
                .view(AnyView(header), keepTogether: false, keepWithNext: true),
                .view(AnyView(ProbabilityDistributionPlotView(plot: plot)), keepTogether: false)
            ]
            for table in tables where !ProbabilityDistributionPlot.isPlotTable(table) {
                let summary = VStack(alignment: .leading, spacing: 6) {
                    if let section = table.section { Text(section).font(.headline) }
                    if let title = table.title { Text(title).font(.subheadline) }
                    AnalysisResultsTable(header: table.headers, rows: table.rows.map { $0.map(\.text) })
                }
                parts.append(.view(AnyView(summary), keepTogether: false))
            }
            return try WorkspacePrinting.reportParts(parts)
        }
        if let panels = WorkspacePrinting.standaloneBinnedPanels(run) {
            return try WorkspacePrinting.reportParts(binnedParts(panels))
        }
        if let tables = WorkspacePrinting.standaloneParallelTables(run) {
            var parts: [WorkspacePrinting.ReportPart] = [
                .view(AnyView(VStack(alignment: .leading, spacing: 2) { header }), keepTogether: false)
            ]
            for (index, table) in tables.enumerated() {
                guard let plot = ParallelCoordinates(table: table) else {
                    throw SigmaError.invalid("Не удалось подготовить параллельные координаты.")
                }
                let selected = parallelHighlight?(index)
                for page in ParallelCoordinatesView.pages(plot, highlightedGroup: selected) {
                    parts.append(.view(AnyView(page), keepTogether: true))
                }
            }
            return try WorkspacePrinting.reportParts(parts)
        }
        if let tables = WorkspacePrinting.standaloneMatrixTables(run) {
            var parts: [WorkspacePrinting.ReportPart] = [
                .view(AnyView(VStack(alignment: .leading, spacing: 2) { header }), keepTogether: false)
            ]
            if let matrix = CorrelationMatrixPlot(tables: tables) {
                parts += ScatterPlotMatrix(correlation: matrix).printParts
            } else {
                for table in tables {
                    guard let plot = Correlogram(table: table) else {
                        throw SigmaError.invalid("Не удалось подготовить коррелограмму.")
                    }
                    for page in ResultGraphExport.correlogramRanges(count: plot.coefficients.count) {
                        let view = CorrelogramView(plot: plot, rowRange: page.rows, columnRange: page.columns)
                        parts.append(.view(AnyView(view), keepTogether: false))
                    }
                }
            }
            return try WorkspacePrinting.reportParts(parts)
        }
        if let nested = run.fullyNestedANOVA, run.minitabGraphs?.isEmpty != false, run.minitabTables?.isEmpty != false {
            var parts: [WorkspacePrinting.ReportPart] = [.view(AnyView(header), keepTogether: false)]
            parts += FullyNestedANOVAView(result: nested).printParts
            parts.append(.view(AnyView(metrics), keepTogether: false))
            return try WorkspacePrinting.reportParts(parts)
        }
        if run.minitabGraphs?.isEmpty != false, let regression = regressionView, !regression.result.residualHistogram.isEmpty {
            var parts: [WorkspacePrinting.ReportPart] = [
                .view(AnyView(VStack(alignment: .leading, spacing: 8) { reportPrefix; storedGraphsAndTables }), keepTogether: false)
            ]
            if !isGraphPreview { parts.append(.view(AnyView(metrics), keepTogether: false)) }
            parts.append(.view(AnyView(regression.residualHistogram), keepTogether: true))
            return try WorkspacePrinting.reportParts(parts)
        }
        let graphs = run.minitabGraphs ?? []
        let indices = visibleImportedGraphIndices
        // Lay out the chart and its summary separately to avoid stranding the heading below the chart.
        let grouped = run.minitabTables?.isEmpty == false && indices.contains {
            graphs[$0].boxplots != nil || graphs[$0].individualValuePlots != nil
        }
        let charts = run.controlCharts ?? []
        guard !charts.isEmpty || grouped || indices.contains(where: { MinitabImportedGraphView.needsPagination(graphs[$0]) }) else {
            return try WorkspacePrinting.report(reportContent)
        }
        var parts: [WorkspacePrinting.ReportPart] = []
        if charts.isEmpty {
            parts.append(.view(AnyView(VStack(alignment: .leading, spacing: 8) {
                reportPrefix; storedGraphsBeforeImported
            }), keepTogether: false))
        } else {
            parts.append(.view(AnyView(reportHeading), keepTogether: false, keepWithNext: true))
            for series in charts { parts += controlChart(series).printParts }
            parts.append(.view(AnyView(VStack(alignment: .leading, spacing: 8) {
                analysisSections; storedGraphsBeforeImported
            }), keepTogether: false))
        }
        for index in indices {
            let graph = graphs[index]
            let rows = MinitabImportedGraphView.marginalReferenceRows(graph) ?? []
            let isSimpleMarginal = MarginalPlot(importedGraph: graph) != nil && graph.tables?.isEmpty != false
                && graph.effectPareto == nil && graph.reportCard == nil && graph.detectionScale == nil && graph.pairedDependence == nil
            parts.append(.view(AnyView(MinitabImportedGraphView(graph: graph, showTitle: graph.title != run.title,
                                showMarginalReferenceList: rows.isEmpty)), keepTogether: isSimpleMarginal))
            if !rows.isEmpty { parts.append(.coloredTextRows(rows)) }
        }
        parts.append(.view(AnyView(VStack(alignment: .leading, spacing: 20) {
            Section { storedGraphsAfterImported }
            if !isGraphPreview { Section { metrics } }
        }), keepTogether: false))
        return try WorkspacePrinting.reportParts(parts)
    }

    private func openFishboneOptions(in sheet: Worksheet) {
        do {
            fishboneEdit = FishboneEdit(options: try Fishbone.options(for: run, in: sheet), report: run, source: sheet)
        } catch {
            fishboneIssue = error.localizedDescription
        }
    }

    @ViewBuilder
    private var cartActions: some View {
        if let chooseCART, source != nil, run.cartAlternatives.count > 1 {
            Menu("Выбрать альтернативное дерево") {
                ForEach(run.cartAlternatives.filter { $0.offset != 0 }) { alternative in
                    Button("Конечных узлов: \(alternative.terminalNodes)") { chooseCART(alternative.offset) }
                }
            }
        }
        if let predictTree { Button("Прогноз", action: predictTree) }
        if let chooseAutomaticAlternative {
            Button("Выбрать альтернативную модель", action: chooseAutomaticAlternative)
        }
        if let chooseAlternativeModel, !outdated, !run.marsAlternativeModelIndices.isEmpty {
            Menu("Выбрать альтернативную модель") {
                ForEach(run.marsAlternativeModelIndices, id: \.self) { index in
                    Button("Базисных функций: \(index - 1)") { chooseAlternativeModel(index) }
                }
            }
        }
        if let chooseAlternativeModel, !outdated, !run.treeNetAlternativeModelNumbers.isEmpty {
            Menu("Выбрать альтернативную модель") {
                ForEach(run.treeNetAlternativeModelNumbers, id: \.self) { number in
                    Button("Модель \(number)") { chooseAlternativeModel(number) }
                }
            }
        }
        if let tuneTreeNetModel, !outdated, run.canTuneTreeNetModel {
            Button("Подобрать гиперпараметры") { tunesTreeNet = true }
                .sheet(isPresented: $tunesTreeNet) {
                    TreeNetTuningDialog(allowsSubsample: run.treeNetTuningAllowsSubsample, submit: tuneTreeNetModel)
                }
        }
        if let addTreeNetPartialDependence, let source {
            let columns = run.treeNetPartialDependenceColumns.compactMap { id in source.columns.first { $0.id == id } }
            Button("Графики одного предиктора") { selectsTreeNetPredictor = true }
                .sheet(isPresented: $selectsTreeNetPredictor) {
                    TreeNetPartialDependenceDialog(columns: columns, submit: addTreeNetPartialDependence)
                }
            if columns.count > 1 {
                Button("Графики двух предикторов") { selectsTreeNetPair = true }
                    .sheet(isPresented: $selectsTreeNetPair) {
                        TreeNetPartialDependenceDialog(columns: columns, paired: true, submit: addTreeNetPartialDependence)
                    }
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        if let source, !isPrinting {
            Button(action: backToSheet) { Label(source.name, systemImage: "tablecells") }
                .buttonStyle(.link)
        } else {
            Label(run.worksheet, systemImage: "tablecells").foregroundStyle(.secondary)
        }
        if outdated {
            Label(source == nil ? "Исходный лист удалён" : "Данные изменились после этого расчёта",
                  systemImage: "clock.arrow.circlepath")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        Text(run.title)
            .font(.system(size: 28, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
        Text(run.inputs.joined(separator: " · "))
            .font(.title3)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        if !run.parameters.isEmpty {
            Text(run.parameters.joined(separator: "   ·   "))
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func controlChart(_ series: ControlChartSeries) -> ControlChartView {
        let betweenWithin = run.minitabCommandLines?.first?.uppercased().hasPrefix("BWCH") == true
        return ControlChartView(series: series, accent: accent, interactive: !isPrinting || series.rareEventSplit == nil,
                                subgroupMeans: betweenWithin, standardized: ControlChartTables.isShortRun(run.minitabCommandLines ?? []),
                                stacked: betweenWithin,
                                lineStyles: (try? ControlLineStyles(lines: run.minitabCommandLines ?? [])) ?? .init())
    }

    @ViewBuilder
    private var capabilityAndGageResults: some View {
        if let diagnostic = run.dispersionDiagnostic {
            AttributeDispersionView(result: diagnostic, accent: accent)
        }
        if let capability = run.attributeCapability {
            AttributeCapabilityView(result: capability, accent: accent,
                                    store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let capability = run.nonparametricCapability {
            NonparametricCapabilityView(result: capability, accent: accent,
                                        store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let capability = run.nonnormalCapability {
            if isPrinting {
                NonnormalCapabilityReport(result: capability, accent: accent, forExport: true)
            } else {
                NonnormalCapabilityView(result: capability, accent: accent,
                                        store: outdated ? nil : storeAnalysisColumns).id(run.id)
            }
        }
        if let capability = run.normalCapability {
            if isPrinting {
                if capability.sixpack != nil, let title = capability.options.graphTitle { Text(title).font(.headline) }
                NormalCapabilityReport(result: capability, accent: accent, forExport: true)
            } else {
                NormalCapabilityView(result: capability, accent: accent,
                                      store: outdated ? nil : storeAnalysisColumns).id(run.id)
            }
        }
        if let gage = run.gageRR {
            GageRRView(result: gage, accent: accent).id(run.id)
        }
        if let expanded = run.expandedGage {
            ExpandedGageView(result: expanded, accent: accent, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let emp = run.emp {
            EMPView(result: emp, accent: accent, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let gage = run.typeOneGage {
            TypeOneGageView(result: gage, accent: accent).id(run.id)
        }
        if let gage = run.gageLinearity {
            GageLinearityView(result: gage, accent: accent).id(run.id)
        }
        if let gage = run.gageRunChart {
            GageRunChartView(result: gage, accent: accent, brushing: brushing).id(run.id)
        }
        if let gage = run.attributeGage {
            AttributeGageView(result: gage, accent: accent, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let agreement = run.attributeAgreement {
            AttributeAgreementView(result: agreement, accent: accent).id(run.id)
        }
        if let johnson = run.johnson {
            JohnsonTransformationView(result: johnson, accent: accent, source: source,
                                      store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let identification = run.distributionIdentification {
            let transform: ((DistributionIdentification.Model) throws -> Void)? = if let source, !outdated {
                { model in try storeAnalysisColumns(identification.transformed(model, from: source)) }
            } else {
                nil
            }
            DistributionIdentificationView(result: identification, accent: accent, transformed: transform).id(run.id)
        }
    }

    @ViewBuilder
    private var reliabilityAndExperimentResults: some View {
        if let identification = run.reliabilityDistributionID {
            ReliabilityDistributionIDView(result: identification).id(run.id)
        }
        if let lifeTest = run.reliabilityLifeTest {
            ReliabilityLifeTestView(result: lifeTest).id(run.id)
        }
        if let prediction = run.warrantyPrediction {
            WarrantyPredictionView(result: prediction, accent: accent).id(run.id)
        }
        if let result = run.coxRegression {
            CoxRegressionView(result: result, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let result = run.lifeRegression {
            LifeRegressionView(result: result, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let result = run.twoLevelFactorial ?? run.generalFactorialDesign {
            let columns = source.map { Array($0.columns.prefix(run.inputs.count + 4)) }
            TwoLevelFactorialResultView(run: run, report: result, stored: outdated ? nil : columns).id(run.id)
        }
        if let result = run.factorialAnalysis {
            FactorialAnalysisView(result: result, tint: accent, store: outdated ? nil : storeAnalysisColumns, worksheet: source).id(run.id)
        }
        if let result = run.binaryFactorialAnalysis {
            BinaryFactorialAnalysisView(result: result, tint: accent, store: outdated ? nil : storeAnalysisColumns).id(run.id)
            if let model = result.predictionModel {
                DisclosureGroup("Прогноз по сохранённой модели") {
                    GeneralizedForecastView(fit: .binary(model), source: run, addResult: addResult)
                }
                .id(run.id)
            }
        }
        if let result = run.probit {
            ProbitView(result: result, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let growth = run.parametricGrowth {
            ParametricGrowthView(result: growth, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let growth = run.repairableGrowth {
            RepairableGrowthView(result: growth).id(run.id)
        }
        if let overview = run.reliabilityDistributionOverview {
            ReliabilityDistributionOverviewView(result: overview).id(run.id)
        }
        if let automatic = run.automatedCapability {
            if isPrinting {
                AutomatedCapabilityReport(result: automatic, accent: accent, forExport: true)
            } else {
                AutomatedCapabilityView(result: automatic, accent: accent, source: source, outdated: outdated,
                                        addResult: addResult).id(run.id)
            }
        }
    }

    @ViewBuilder
    private var distributionAndComparisonResults: some View {
        if let tolerance = run.toleranceIntervals {
            ToleranceIntervalsView(result: tolerance, accent: accent).id(run.id)
        }
        if let sampling = run.variableAcceptanceSampling {
            VariableAcceptanceSamplingView(result: sampling, accent: accent).id(run.id)
        }
        if let decision = run.acceptanceDecision {
            AcceptanceDecisionView(result: decision).id(run.id)
        }
        if let sampling = run.acceptanceSampling {
            AcceptanceSamplingView(result: sampling, accent: accent).id(run.id)
        }
        if let plan = run.estimationTestPlan {
            EstimationTestPlanView(result: plan).id(run.id)
        }
        if let plan = run.acceleratedTestPlan {
            AcceleratedTestPlanView(result: plan).id(run.id)
        }
        if let plan = run.demonstrationTestPlan {
            DemonstrationTestPlanView(result: plan, accent: accent).id(run.id)
        }
        if let sampleSize = run.toleranceSampleSize {
            ToleranceSampleSizeView(result: sampleSize).id(run.id)
        }
        if let first = run.histogram.first, let last = run.histogram.last,
           first.lower.isFinite, last.upper.isFinite, first.lower < last.upper {
            HistogramPlotView(bins: run.histogram, accent: accent)
        }
        if let anova = run.oneWayANOVA {
            OneWayANOVAView(result: anova, accent: accent)
        }
        if let anova = run.fullyNestedANOVA {
            FullyNestedANOVAView(result: anova)
        }
        if let mixed = run.mixedEffects, run.mixedTablesOnly != true {
            MixedEffectsView(result: mixed, accent: accent, source: run, sheets: sheets,
                             addResult: addResult, addSheet: addSheet)
            .id(run.id)
        }
        if let ranks = run.rankTest {
            RankTestView(result: ranks)
        }
        if let friedman = run.friedman {
            FriedmanResultView(result: friedman)
            saveNonparametricFits(friedman.diagnostics)
        }
        if let mood = run.moodMedian {
            MoodMedianResultView(result: mood)
            saveNonparametricFits(mood.diagnostics)
        }
        if let report = run.oneSampleNonparametric {
            OneSampleNonparametricView(report: report)
        }
        if let components = run.principalComponents {
            PrincipalComponentsView(result: components, initialPlot: run.principalComponentsPlot,
                                    store: outdated ? nil : { storeAnalysisColumns(components.columns($0)) })
        }
        if let kMeans = run.kMeans {
            KMeansView(result: kMeans, storeColumns: outdated ? nil : storeAnalysisColumns)
        }
    }

    @ViewBuilder
    private var timeSeriesResults: some View {
        if let timeSeries = run.timeSeriesPlot {
            TimeSeriesPlotView(result: timeSeries, store: outdated || isGraphPreview ? nil : storeAnalysisColumns,
                               allowExport: !isGraphPreview, brushing: isGraphPreview ? nil : brushing,
                               cursor: isGraphPreview ? nil : timeSeriesCursor).id(run.id)
        }
        if let average = run.movingAverage {
            MovingAverageView(result: average, store: outdated ? nil : storeAnalysisColumns, brushing: brushing).id(run.id)
        }
        if let exponential = run.singleExponential {
            SmoothingResultView(result: exponential, store: outdated ? nil : storeAnalysisColumns, brushing: brushing).id(run.id)
        }
        if let exponential = run.doubleExponential {
            SmoothingResultView(result: exponential, store: outdated ? nil : storeAnalysisColumns, brushing: brushing,
                                componentOutputs: DoubleExponential.Component.allCases.map { component in
                (component.label, { exponential.output(component: component) })
            }).id(run.id)
        }
        if let winters = run.holtWinters {
            SmoothingResultView(result: winters, store: outdated ? nil : storeAnalysisColumns, brushing: brushing,
                                componentOutputs: HoltWinters.Component.allCases.map { component in
                (component.label, { winters.output(component: component) })
            }).id(run.id)
        }
        if let arima = run.arima {
            if let selection = run.automaticARIMA {
                AutomaticARIMAResultView(result: selection, model: arima,
                                         store: outdated ? nil : storeAnalysisColumns,
                                         choose: outdated ? nil : chooseARIMA).id(run.id)
            } else {
                ARIMAResultView(result: arima, store: outdated ? nil : storeAnalysisColumns).id(run.id)
            }
        }
        if let adf = run.adf {
            AugmentedDickeyFullerView(result: adf).id(run.id)
        }
        if let boxCox = run.boxCoxTimeSeries {
            TimeSeriesBoxCoxView(result: boxCox, store: outdated ? nil : storeAnalysisColumns).id(run.id)
        }
        if let trend = run.trendAnalysis {
            TrendAnalysisView(result: trend, store: outdated ? nil : storeAnalysisColumns, brushing: brushing).id(run.id)
        }
        if let decomposition = run.decomposition {
            SeasonalDecompositionView(result: decomposition, store: outdated ? nil : storeAnalysisColumns,
                                      brushing: brushing).id(run.id)
        }
        if let series = run.seriesCorrelations {
            SeriesCorrelationsView(result: series, store: outdated ? nil : storeAnalysisColumns)
        }
    }

    @ViewBuilder
    private var multivariateResults: some View {
        if let multiple = run.multipleCorrespondence {
            MultipleCorrespondenceView(result: multiple, store: outdated ? nil : storeAnalysisColumns)
        }
        if let correspondence = run.correspondence {
            CorrespondenceView(result: correspondence, store: outdated ? nil : storeAnalysisColumns)
        }
        if let items = run.itemAnalysis {
            ItemAnalysisView(result: items)
        }
        if let discriminant = run.discriminant {
            DiscriminantView(result: discriminant, storeColumns: outdated ? nil : storeAnalysisColumns)
        }
        if let clustering = run.clustering {
            let used = Set(source?.storedMatrixIDs ?? [])
            let next = (1...(used.count + 1)).first { !used.contains($0) } ?? 1
            ClusteringView(result: clustering, nextMatrix: next, storeColumns: outdated ? nil : storeAnalysisColumns,
                           storeMatrix: outdated ? nil : storeAnalysisMatrix)
        }
        if let factor = run.factorAnalysis {
            FactorAnalysisView(result: factor, run: run, store: outdated ? nil : storeAnalysisColumns)
        }
        if let predictions = run.mixedPrediction, predictions.showMarginal != false || predictions.showConditional != false {
            MixedPredictionTable(report: predictions)
            Button("Сохранить как лист") { addSheet(run.title, predictions.worksheetColumns()) }
        }
        if let comparisons = run.mixedComparisons, comparisons.showIntervals {
            MixedComparisonIntervals(result: comparisons).id(run.id)
        }
        if let profile = run.predictiveOptimization {
            Section {
                Group {
                    if let predictiveProfile {
                        PredictiveOptimizationProfileView(profile: profile, score: predictiveProfile.score,
                                                          saveSettings: savePredictiveSettings,
                                                          presentation: predictiveProfile,
                                                          predictSettings: predictFromProfile).id(run.id)
                    } else {
                        Text("Для пересчёта профиля нужны исходные модели и данные.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        if let optimized = run.responseOptimization, optimized.showsPlot {
            ResponseOptimizerResultView(result: optimized).id(run.id)
        }
        if !isPrinting, !outdated, let source, let model = optimizationModel(run), !optimizerModels.isEmpty {
            DisclosureGroup(ResponseOptimizer.title) {
                ResponseOptimizerForm(models: optimizationCandidates(first: model).map { .linear($0, errorDF: nil) }, selected: model.response,
                                      worksheet: source, addResult: addResult)
            }
            .id(run.id)
        }
        if let grid = run.surfacePlot {
            ResponseSurfacePlotView(grid: grid).id(run.id)
        }
        if !isPrinting, let model = optimizationModel(run),
           model.predictors.filter({ !$0.isCategorical }).count >= 2 {
            DisclosureGroup("Графики поверхности отклика") {
                ResponseSurfacePlotForm(model: model, source: run, worksheet: source, addResult: addResult)
            }
            .id(run.id)
        }
        if let regressionView { regressionView.id(run.id) }
        if !isPrinting, run.mixedEffects == nil, !outdated, let source, !run.comparisonTerms.isEmpty {
            DisclosureGroup("Сравнение средних") {
                MeanComparisonForm(source: run, worksheet: source, addResult: addResult)
            }
            .id(run.id)
        }
    }

    @ViewBuilder
    private var regressionResults: some View {
        if let line = run.fittedLine {
            FittedLineView(result: line, tint: accent)
        }
        if let model = run.storedResponseSurface ?? run.storedLinearRegression ?? run.factorialPredictionModel {
            DisclosureGroup("Прогноз по сохранённой модели") {
                RegressionPredictionView(model: model, source: run, addResult: addResult)
            }
            .id(run.id)
        }
        if let logistic = run.binaryLogistic {
            BinaryLogisticView(result: logistic, source: run, accent: accent, addResult: addResult, addSheet: addSheet)
                .id(run.id)
        }
        if let poisson = run.poissonRegression {
            PoissonResultView(result: poisson, source: run, tint: accent, addResult: addResult, addSheet: addSheet)
                .id(run.id)
        }
        if let stored = run.storedGeneralizedModel {
            StoredGeneralizedModelView(model: stored, source: run, addResult: addResult)
                .id(run.id)
        }
        if !isPrinting, let fit = run.predictionFit, let source {
            DisclosureGroup("Прогноз по столбцам") {
                GeneralizedBatchView(fit: fit, model: run, sheet: source, addResult: addResult, store: storePrediction)
            }
        }
        if let batch = run.generalizedPrediction {
            GeneralizedBatchResultView(report: batch, store: outdated ? nil : storePrediction)
        }
        let varianceSummary = run.twoVarianceSummary
        if let varianceSummary {
            TwoVarianceSummaryView(summary: varianceSummary)
        }
        let normality = run.minitabTables.flatMap(NormalityTest.read)
        if let normality {
            NormalProbabilityPlotView(plot: normality.plot, count: normality.count, title: normality.graphTitle,
                                      accent: accent, confidence: nil, normality: normality)
        }
        if let paragraphs = run.minitabOutputText {
            if run.title == SessionCommands.writeTitle {
                let data = Text(verbatim: paragraphs.joined(separator: "\n"))
                if isPrinting {
                    data.font(.custom("Menlo", size: 10))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.horizontal) {
                        data.font(.system(.body, design: .monospaced))
                            .fixedSize()
                            .textSelection(.enabled)
                    }
                }
            } else {
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(verbatim: paragraphs[index]).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var experimentActions: some View {
        if run.offersScreeningModel == true, let source,
           ResponseSurfaceAnalysis.designColumns(for: source, screening: true) != nil {
            Button("Подобрать модель отсеивающего плана…", action: fitScreeningModel)
        }
        if run.offersExperimentChecklist == true {
            Button("Подготовка к эксперименту…") { showsExperimentChecklist = true }
                .sheet(isPresented: $showsExperimentChecklist) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Подготовка к эксперименту").font(.title2.bold())
                        DisclosureGroup("Подготовьте участников") {
                            Text("Согласуйте, кто выставляет уровни факторов, кто измеряет отклик и куда записывает результат каждого опыта.")
                        }
                        DisclosureGroup("Проверьте измерительную систему") {
                            Text("Измерьте один и тот же образец несколько раз. Если измерения выполняют разные люди, сравните их результаты с учётом величины эффекта, который нужно обнаружить.")
                        }
                        DisclosureGroup("Проверьте сочетания уровней факторов") {
                            Text("Просмотрите строки плана вместе с исполнителями. Убедитесь, что каждое сочетание настроек достижимо и опыт можно провести безопасно.")
                        }
                        DisclosureGroup("Проведите пробный опыт") {
                            Text("Если позволяют время и материалы, пройдите весь цикл от настройки до записи отклика. Уточните инструкцию до начала основной серии.")
                        }
                        HStack {
                            Spacer()
                            Button("Закрыть") { showsExperimentChecklist = false }
                                .keyboardShortcut(.cancelAction)
                        }
                    }
                    .padding(24)
                    .frame(width: 490)
                    .fixedSize(horizontal: false, vertical: true)
                }
        }
        if run.offersCollectionForm == true, let source,
           let layout = source.factorialLayout ?? source.responseSurfacePlan?.columns {
            Button("Печать бланка сбора данных…") {
                do { try CollectionForm.printForm(sheet: source, layout: layout) }
                catch { printError = error.localizedDescription }
            }
            .alert("Печать бланка", isPresented: Binding(get: { printError != nil }, set: {
                if !$0 { printError = nil }
            })) { Button("Закрыть", role: .cancel) {} } message: { Text(printError ?? "") }
        }
    }

    private var visibleImportedGraphIndices: [Int] {
        guard let graphs = run.minitabGraphs else { return [] }
        let varianceSummary = run.twoVarianceSummary
        return graphs.indices.filter { index in
            let graph = graphs[index]
            if run.attributeAgreement != nil, AttributeAgreement.isExportGraph(graph) { return false }
            if run.gageLinearity != nil, GageLinearity.isExportGraph(graph) { return false }
            if varianceSummary != nil,
               graph.boxplots == nil, graph.histograms == nil, graph.heatmap == nil, graph.bars == nil,
               let plots = graph.individualValuePlots, !plots.isEmpty,
               plots.allSatisfy({ $0.showsIndividualSymbols == false }) { return false }
            if let plots = run.tTestPlots, plots.duplicates(graph) { return false }
            return true
        }
    }

    @ViewBuilder
    private var storedGraphsBeforeImported: some View {
        let cartCost = run.cartClassificationCostPlot ?? run.cartRegressionFitPlot
        if let graph = cartCost {
            MinitabImportedGraphView(graph: graph)
        }
        let cartImportance = run.cartImportancePlot
        if let graph = cartImportance {
            MinitabImportedGraphView(graph: graph)
        }
    }

    @ViewBuilder
    private var storedGraphsAndTables: some View {
        storedGraphsBeforeImported
        if let graphs = run.minitabGraphs {
            ForEach(visibleImportedGraphIndices, id: \.self) { index in
                MinitabImportedGraphView(graph: graphs[index], showTitle: graphs[index].title != run.title, brushing: brushing)
            }
        }
        storedGraphsAfterImported
    }

    @ViewBuilder
    private var storedGraphsAfterImported: some View {
        let varianceSummary = run.twoVarianceSummary
        let normality = run.minitabTables.flatMap(NormalityTest.read)
        let cartCost = run.cartClassificationCostPlot ?? run.cartRegressionFitPlot
        let cartImportance = run.cartImportancePlot
        if let pareto = run.pareto { ParetoChartView(result: pareto) }
        if let chart = run.processRunChart { ProcessRunChartView(result: chart, accent: accent) }
        let equivalence = run.minitabTables?.lazy.compactMap(OneSampleEquivalence.Plot.init(table:)).first
        let profiles = run.minitabTables?.first { $0.section == TwoSampleEquivalence.profileSection }
            .flatMap(PairedEquivalenceProfileView.init(table:))
        let crossoverGraphs = run.minitabTables?.compactMap(CrossoverEquivalenceGraphView.init(table:)) ?? []
        if let equivalence {
            EquivalenceIntervalView(plot: equivalence, againstTarget: run.title.hasPrefix(OneSampleEquivalence.title))
        }
        if let profiles { profiles }
        ForEach(crossoverGraphs.indices, id: \.self) { crossoverGraphs[$0] }
        if let plots = run.tTestPlots {
            let equivalence = [OneSampleEquivalence.title, TwoSampleEquivalence.title, TwoSampleEquivalence.pairedTitle].contains { run.title.hasPrefix($0) }
            TTestPlotsView(plots: plots, accent: accent, showsInference: !equivalence)
        }
        if let tables = run.minitabTables?.filter({
            if let cartImportance, $0.title == cartImportance.title { return false }
            if let cartCost, $0.title == cartCost.title { return false }
            return (run.attributeAgreement == nil || !AttributeAgreement.isExportTable($0))
                && (run.gageLinearity == nil || !GageLinearity.isExportTable($0))
                && (run.normalCapability == nil || !NormalCapability.isExportTable($0))
                && (run.moodMedian == nil || !MoodMedianTest.isExportTable($0))
                && (run.factorialAnalysis == nil || !FactorialAnalysis.isExportTable($0))
                && (run.binaryFactorialAnalysis?.responseSurface != true || $0.section != BinaryFactorialAnalysis.surfaceTableSection)
                && (run.oneWayANOVA == nil || !OneWayANOVA.isExportTable($0))
        }),
           !tables.isEmpty {
            if let table = tables.first(where: { $0.title == PoissonGoodness.countsTitle && $0.headers.count == 5 }) {
                PoissonGoodnessView(table: table, command: run.minitabCommandLines ?? [])
            }
            let mixtureTrace = MixtureTrace.Plot(tables: tables)
            if let mixtureTrace { MixtureTraceView(plot: mixtureTrace).id(run.id) }
            let mixtureGrids = MixtureGrid.Plot.plots(in: tables)
            let mixtureGridIndices = Set(mixtureGrids.flatMap { $0.index..<($0.index + ($0.plot.samples.isEmpty ? 3 : 4)) })
            if let first = mixtureGrids.first?.plot, mixtureGrids.count <= 10,
               mixtureGrids.allSatisfy({ first.matchesOverlayGeometry(of: $0.plot) }) {
                MixtureGridView(plot: first, overlayLayers: mixtureGrids.map(\.plot)).id(run.id)
            } else if mixtureGrids.count > 1 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), alignment: .topLeading)], alignment: .leading) {
                    ForEach(mixtureGrids, id: \.index) { MixtureGridView(plot: $0.plot) }
                }
            } else if let mixtureGrid = mixtureGrids.first {
                MixtureGridView(plot: mixtureGrid.plot).id(run.id)
            }
            let ecdfPanels = EmpiricalCDF.panels(in: tables)
            let ecdf = tables.contains(where: EmpiricalCDF.isPanelTable) ? nil : EmpiricalCDF(tables: tables)
            if let ecdf { EmpiricalCDFView(plot: ecdf, inputs: run.inputs, brushing: brushing, sourceRowCount: source?.rowCount, source: source, run: run).id(run.id) }
            if let first = ecdfPanels.first {
                VStack(alignment: .leading, spacing: 10) {
                    ECDFPanelHeader(plot: first.plot)
                    panelGrid(count: ecdfPanels.count, layout: first.layout) { index in
                        let panel = ecdfPanels[index]
                        if !panel.name.isEmpty { Text(panel.name).font(.subheadline) }
                        EmpiricalCDFView(plot: panel.plot, inputs: run.inputs, brushing: brushing,
                                          sourceRowCount: source?.rowCount, source: source, run: run, showAnnotations: false)
                    }
                    ECDFPanelFootnotes(plot: first.plot)
                }.id(run.id)
            }
            let probabilityPlot = GroupedProbabilityPlot(tables: tables)
            if let probabilityPlot {
                GroupedProbabilityPlotView(plot: probabilityPlot, brushing: brushing,
                                           printedResultTitle: isPrinting && !isGraphPreview ? run.title : nil).id(run.id)
            }
            if let stability = tables.first(where: { $0.section == StabilityStudy.plotSection }) {
                StabilityShelfLifePlot(table: stability)
            }
            if let curve = tables.first(where: { $0.section == NonlinearRegression.curveSection }) { NonlinearFitPlot(table:curve) }
            let selections = tables.filter { $0.section == PartialLeastSquares.selectionPlot }
            ForEach(selections.indices, id: \.self) { i in PLSSelectionPlot(table: selections[i]) }
            if let orthogonal = tables.first(where: { $0.section == OrthogonalRegression.plotSection }) {
                OrthogonalRegressionPlot(table: orthogonal)
            }
            let signalPlots = tables.filter { $0.section == TaguchiAnalysis.signalPlotSection }
            if !signalPlots.isEmpty { TaguchiSignalPlots(tables: signalPlots) }
            let residualTables = tables.filter { $0.section == BalancedANOVA.residualSection }
            ForEach(residualTables.indices, id: \.self) { i in
                if let report = BalancedANOVA.residualReport(residualTables[i]) {
                    if residualTables.count > 1 { Text(residualTables[i].headers[0]).font(.headline) }
                    SeriesResidualPlots(diagnostics: report.diagnostics, fits: report.fits, residuals: report.residuals,
                                        fourPack: report.fourPack, orderAxis: report.orderAxis, connectsOrder: report.connectsOrder)
                }
            }
            let anom = tables.filter(AnalysisOfMeans.isPlotTable)
            if !anom.isEmpty { AnalysisOfMeansReportView(tables: anom, title: run.title) }
            let rawOptions = tables.indices.filter {
                tables[$0].section == RawEffectsPlot.optionsSection || tables[$0].section == TaguchiAnalysis.interactionMatrixSection
            }
            let rawGroups = rawOptions.compactMap { index -> [Int]? in
                let option = tables[index]
                let width = option.section == TaguchiAnalysis.interactionMatrixSection ? 2 : 6
                guard !option.rows.isEmpty, option.rows.allSatisfy({ $0.count == width }) else { return nil }
                let panels = tables.indices.dropFirst(index + 1).prefix { tables[$0].section == RawEffectsPlot.panelSection }
                guard !panels.isEmpty, panels.allSatisfy({ tables[$0].headers.count == 3 && tables[$0].rows.allSatisfy { $0.count == 3 } }) else { return nil }
                return [index] + panels
            }
            let rawIndices = Set(rawGroups.joined())
            ForEach(rawGroups, id: \.self) { group in
                FactorialEffectsPlotView(tables: group.dropFirst().map { tables[$0] }, settings: tables[group[0]])
            }
            let cubes = tables.indices.compactMap { index in
                FactorialCubePlot(table: tables[index]).map { (index: index, plot: $0) }
            }
            let cubeIndices = Set(cubes.map(\.index))
            ForEach(cubes, id: \.index) { FactorialCubePlotView(plot: $0.plot) }
            let overlay = OverlaidContour(tables:tables)
            if let overlay { OverlaidContourView(plot:overlay).id(run.id) }
            let factorialPlots = tables.filter(FactorialEffectsPlot.isPlotTable)
            if !factorialPlots.isEmpty { FactorialEffectsPlotView(tables: factorialPlots).id(run.id) }
            let distribution = ProbabilityDistributionPlot(tables: tables)
            if let distribution { ProbabilityDistributionPlotView(plot: distribution).id(run.id) }
            let bubbles = BubblePlot.panels(in: tables)
            let bubbleIndices = Set(bubbles.flatMap { Array($0.range) })
            if !bubbles.isEmpty {
                panelGrid(count: bubbles.count, layout: bubbles.count > 1 ? bubbles.first?.plot.layout : nil) { index in
                    let panel = bubbles[index].plot
                    if let title = panel.panel { Text(title).font(.subheadline) }
                    MarginalPlotView(plot: panel.scatter, accent: accent, bubbles: panel, brushing: brushing)
                }
            }
            let assistantScatters = MarginalPlot.assistantPanels(in: tables)
            let assistantScatterIndices = Set(assistantScatters.flatMap { Array($0.range) })
            if !assistantScatters.isEmpty {
                panelGrid(count: assistantScatters.count, layout: nil) { index in
                    let panel = assistantScatters[index]
                    Text(panel.name).font(.subheadline)
                    MarginalPlotView(plot: panel.plot, accent: accent, brushing: brushing)
                }
            }
            let marginal = bubbles.isEmpty && assistantScatters.isEmpty ? MarginalPlot(tables: tables) : nil
            if let marginal { MarginalPlotView(plot: marginal, accent: accent, brushing: brushing).id(run.id) }
            let binned = BinnedScatterPlot.plots(in: tables)
            let binnedIndices = Set(binned.flatMap { [$0.index, $0.index + 1] })
            ForEach(binned, id: \.index) { BinnedScatterPlotView(plot: $0.plot) }
            let correlograms = tables.indices.compactMap { index in
                Correlogram(table: tables[index]).map { (index: index, plot: $0) }
            }
            let correlogramIndices = Set(correlograms.map(\.index))
            ForEach(correlograms, id: \.index) { CorrelogramView(plot: $0.plot) }
            let parallelPlots = tables.indices.compactMap { index in
                ParallelCoordinates(table: tables[index]).map { (index: index, plot: $0) }
            }
            let parallelIndices = Set(parallelPlots.map(\.index))
            ForEach(parallelPlots, id: \.index) { ParallelCoordinatesView(plot: $0.plot, highlightedGroup: parallelHighlight?($0.index)) }
            let variability = VariabilityChart(tables: tables)
            if let variability { VariabilityChartView(plot: variability, accent: accent, brushing: brushing).id(run.id) }
            let wafer = WaferPlot(tables: tables)
            if let wafer { WaferPlotView(plot: wafer).id(run.id) }
            let contours = ContourPlot.plots(in: tables)
            let contourIndices = Set(contours.flatMap { $0.index..<($0.index + $0.plot.tableCount) })
            if contours.first?.plot.settings.modelPanel == true {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 318), alignment: .topLeading)], alignment: .leading) {
                    ForEach(contours, id: \.index) { ContourPlotView(plot: $0.plot, allowSave: !isPrinting) }
                }
            } else {
                ForEach(contours, id: \.index) { ContourPlotView(plot: $0.plot, allowSave: !isPrinting) }
            }
            let scatter3D = ScatterPlot3D.plots(in: tables)
            let scatter3DIndices = Set(scatter3D.flatMap { $0.index..<($0.index + $0.plot.tableCount) })
            if scatter3D.first?.plot.settings.modelPanel == true {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 318), alignment: .topLeading)], alignment: .leading) {
                    ForEach(scatter3D, id: \.index) { ScatterPlot3DView(plot: $0.plot, allowSave: !isPrinting) }
                }
            } else {
                ForEach(scatter3D, id: \.index) { ScatterPlot3DView(plot: $0.plot, allowSave: !isPrinting) }
            }
            let outliers = tables.indices.compactMap { index in
                OutlierTest.Plot(table: tables[index]).map { (index: index, plot: $0) }
            }
            let outlierIndices = Set(outliers.map(\.index))
            ForEach(outliers, id: \.index) { OutlierPlotView(plot: $0.plot, accent: accent) }
            let fishbone = Fishbone(tables: tables)
            let fishboneTableIndex = fishbone == nil ? nil : tables.indices.first { Fishbone.isTable(tables[$0]) }
            if let fishbone {
                VStack(alignment: .leading, spacing: 10) {
                    if let source {
                        Button("Параметры графика…") { openFishboneOptions(in: source) }
                            .buttonStyle(.bordered)
                    }
                    FishboneView(chart: fishbone, changeEllipses: annotateFishbone)
                        .contextMenu {
                            if let source {
                                Button("Параметры графика…") { openFishboneOptions(in: source) }
                            }
                        }
                }
                .sheet(item: $fishboneEdit) { edit in
                    FishboneOptionsDialog(options: edit.options, source: edit.source) {
                        try editFishbone($0, edit.report, edit.source)
                    }
                }
                .alert("Параметры графика", isPresented: Binding(
                    get: { fishboneIssue != nil }, set: { if !$0 { fishboneIssue = nil } }
                )) {
                    Button("Закрыть", role: .cancel) { fishboneIssue = nil }
                } message: {
                    Text(fishboneIssue ?? "")
                }
            }
            let pie = tables.lazy.compactMap(PieChart.init(table:)).first
            if let pie { PieChartView(chart: pie, accent: accent).id(run.id) }
            let dots = tables.indices.compactMap { index in
                DotPlot(table: tables[index]).map { (index: index, plot: $0) }
            }
            let dotIndices = Set(dots.map(\.index))
            let dotFigures = Dictionary(grouping: dots) { $0.index - $0.plot.panelIndex }
            ForEach(dotFigures.keys.sorted(), id: \.self) { key in
                if let panels = dotFigures[key] {
                    panelGrid(count: panels.count, layout: panels.first?.plot.panelLayout) { index in
                        DotPlotView(plot: panels[index].plot, accent: accent, brushing: brushing)
                    }
                }
            }
            let acceptanceTables = tables.indices.filter { tables[$0].section == AcceptanceControlChart.section }
            ForEach(acceptanceTables, id: \.self) { i in AcceptanceControlChartView(table: tables[i]) }
            let boxCoxProfile = tables.first { $0.section == ControlBoxCox.section }
            if let boxCoxProfile, let summary = tables.first(where: { $0.section == ControlBoxCox.summarySection }) {
                ControlBoxCoxView(table: boxCoxProfile, summary: summary)
            }
            let symmetryPoints = tables.first { $0.section == SymmetryPlot.pointsSection }
            let symmetryHistogram = tables.first { $0.section == SymmetryPlot.histogramSection }
            if let symmetryPoints, let symmetryHistogram {
                SymmetryPlotView(distances: symmetryPoints, histogram: symmetryHistogram, brushing: brushing).id(run.id)
            }
            let fittedHistograms = tables.indices.compactMap { index in
                FittedHistogram(table: tables[index]).map { (index: index, plot: $0) }
            }
            let summaryBoxIndex = tables.firstIndex { $0.section == GraphicalSummary.boxTitle }
            let fittedHistogramIndices = Set(fittedHistograms.map(\.index))
            let summaryIntervals = tables.firstIndex { $0.section == GraphicalSummary.intervalSection }
            let summaryStatistics = tables.firstIndex { $0.title == "Описательная статистика" }
            let hasSummary = summaryBoxIndex != nil && summaryIntervals != nil && summaryStatistics != nil && !fittedHistograms.isEmpty
            if hasSummary, let summaryBoxIndex, let summaryIntervals, let summaryStatistics, let histogram = fittedHistograms.first {
                GraphicalSummaryView(histogram: histogram.plot, statistics: tables[summaryStatistics],
                                     box: tables[summaryBoxIndex], intervals: tables[summaryIntervals])
            } else {
                ForEach(fittedHistograms, id: \.index) { item in
                    FittedHistogramView(plot: item.plot, bars: fittedHistogramBars?(item.index, item.plot.showsBars)).id(run.id)
                }
            }
            let plot = CorrelationMatrixPlot(tables: tables)
            if let plot { ScatterPlotMatrix(correlation: plot).id(run.id) }
            let verb = run.minitabCommandLines?.first?.prefix { !$0.isWhitespace && $0 != ";" && $0 != "." }.uppercased()
            let displayed = verb == "PRINT" || verb == "PRIN"
            let curves = TestPower.curves(in: tables)
            let covariance = verb.map { $0.count >= 4 && "COVARIANCE".hasPrefix($0) } ?? false
            let correlation = verb.map { $0.count >= 4 && "CORRELATION".hasPrefix($0) } ?? false
            if !isPrinting, ["RTREE", "IERTREE", "CTREE", "IECTREE"].contains(verb ?? ""),
               let table = tables.first(where: { $0.title == "Узлы дерева" }),
               let diagram = CARTTreeDiagram(table: table) { diagram }
            let standardGLMTables = ["Сводка модели", "ANOVA", "Коэффициенты", "Скорректированные средние"]
            let visible = tables.indices.filter { index in
                if overlay != nil, [OverlaidContour.limitsSection,OverlaidContour.gridSection,OverlaidContour.holdSection].contains(tables[index].section ?? "") { return false }
                if acceptanceTables.contains(index) { return false }
                if boxCoxProfile != nil && [ControlBoxCox.section, ControlBoxCox.summarySection].contains(tables[index].section ?? "") { return false }
                if symmetryPoints != nil && symmetryHistogram != nil,
                   [SymmetryPlot.pointsSection, SymmetryPlot.histogramSection].contains(tables[index].section ?? "") { return false }
                if run.gageRunChart != nil, GageRunChart.isExportSummary(tables[index]) { return false }
                if run.controlCharts != nil, ControlChartTables.isMeasurementPointTable(tables[index]) { return false }
                if ecdf != nil || !ecdfPanels.isEmpty, EmpiricalCDF.isPlotTable(tables[index]) { return false }
                if probabilityPlot != nil, GroupedProbabilityPlot.isPlotTable(tables[index]) { return false }
                if tables[index].section == NonlinearRegression.curveSection || tables[index].section == PartialLeastSquares.selectionPlot || tables[index].section == StabilityStudy.plotSection || tables[index].section == OrthogonalRegression.plotSection || tables[index].section == BalancedANOVA.residualSection { return false }
                if run.generalizedPrediction != nil && tables[index].title?.hasPrefix("Прогноз · ") == true { return false }
                if AnalysisOfMeans.isPlotTable(tables[index]) { return false }
                if tables[index].section == TaguchiAnalysis.signalPlotSection { return false }
                if mixtureTrace != nil,
                   [MixtureTrace.curveSection, MixtureTrace.graphSection].contains(tables[index].section ?? "") { return false }
                if mixtureGridIndices.contains(index) || rawIndices.contains(index) || cubeIndices.contains(index) { return false }
                if equivalence != nil, OneSampleEquivalence.Plot(table: tables[index]) != nil { return false }
                if profiles != nil, tables[index].section == TwoSampleEquivalence.profileSection { return false }
                if crossoverGraphs.contains(where: { $0.section == tables[index].section }) { return false }
                if FactorialEffectsPlot.isPlotTable(tables[index]) { return false }
                if distribution != nil, ProbabilityDistributionPlot.isPlotTable(tables[index]) { return false }
                if marginal != nil, MarginalPlot.isPlotTable(tables[index]) { return false }
                if bubbleIndices.contains(index) || assistantScatterIndices.contains(index) { return false }
                if binnedIndices.contains(index) { return false }
                if correlogramIndices.contains(index) { return false }
                if parallelIndices.contains(index) { return false }
                if variability != nil, VariabilityChart.isInternalTable(tables[index]) || isGraphPreview { return false }
                if wafer != nil, WaferPlot.isPlotTable(tables[index]) { return false }
                if contourIndices.contains(index) || scatter3DIndices.contains(index) { return false }
                if run.responseOptimization?.showsPlot == true,
                   tables[index].section == ResponseOptimizer.title,
                   ["Параметры", "Решение", "Прогноз"].contains(tables[index].title ?? "") { return false }
                if outlierIndices.contains(index) { return false }
                if fishboneTableIndex == index || (fishbone != nil && Fishbone.Ellipse.isTable(tables[index])) { return false }
                if pie != nil, PieChart.isPieTable(tables[index]) { return false }
                if dotIndices.contains(index) { return false }
                if hasSummary && (index == summaryBoxIndex || index == summaryIntervals || index == summaryStatistics) { return false }
                if fittedHistogramIndices.contains(index) { return false }
                if !curves.isEmpty, TestPower.isCurveTable(tables[index]) { return false }
                if plot != nil, CorrelationMatrixPlot.isPlotTable(tables[index]) { return false }
                if run.tTestPlots != nil && TTestPlots.isPlotTable(tables[index]) { return false }
                if varianceSummary != nil && TwoVarianceSummary.isPlotTable(tables[index]) { return false }
                let title = tables[index].title ?? ""
                if normality != nil && title == NormalityTest.pointsTitle { return false }
                if run.processRunChart != nil && title == ProcessRunChart.pointsTitle { return false }
                if run.mixedTablesOnly == false {
                    return ["Условная диагностика", "Маргинальная диагностика", "Ковариации компонентов дисперсии"].contains(title)
                }
                if run.mixedPrediction != nil { return title == "Модель" }
                return run.generalLinearTablesOnly != false || !standardGLMTables.contains(title)
            }
            if !visible.isEmpty, mixtureTrace == nil, mixtureGrids.isEmpty, overlay == nil, acceptanceTables.isEmpty, boxCoxProfile == nil, symmetryPoints == nil, !displayed, !covariance, !correlation, verb != "POWER", plot?.isStandalone != true, ecdf == nil, probabilityPlot == nil, factorialPlots.isEmpty, distribution == nil, marginal == nil, bubbles.isEmpty, assistantScatters.isEmpty, binned.isEmpty, correlograms.isEmpty, fishbone == nil, pie == nil, dots.isEmpty, fittedHistograms.isEmpty, run.title != BestSubsetsRegression.title, run.fittedLine == nil, run.pareto == nil, run.processRunChart == nil,
               parallelPlots.isEmpty, variability == nil, wafer == nil, contours.isEmpty, cubes.isEmpty, verb != "TOST", run.generalLinearTablesOnly == nil, run.mixedTablesOnly == nil, run.mixedPrediction == nil, run.mixedComparisons == nil {
                if run.title != PredictiveResponseOptimizer.predictionTitle {
                    Text(ResultOutputExport.tablesHeading).font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(visible, id: \.self) { index in
                let table = run.inferenceDisplayTable(tables[index])
                if (run.isCARTClassification || run.title == RandomForestClassification.title), !isPrinting,
                   let chart = CARTClassificationChart(table: table) {
                    chart
                } else {
                    if variability == nil, let section = table.section { Text(section).font(.headline).textSelection(.enabled) }
                    if let title = table.title { Text(title).font(.subheadline).textSelection(.enabled) }
                    if displayed {
                        DisplayedDataTable(table: table).id("\(run.id)-\(index)")
                    } else {
                        let probability = table.probabilityColumn(generalLinear: run.generalLinearTablesOnly != nil)
                        AnalysisResultsTable(header: table.headers, rows: table.rows.enumerated().map { row, values in
                            values.enumerated().map { column, cell in
                                let triangle = covariance || (correlation && table.section == "Матрица корреляций")
                                if column == probability, let p = cell.number {
                                    let alpha = table.headers.first == "α" ? values.first?.number : nil
                                    return reportedPValue(p, alpha: alpha)
                                }
                                return triangle && column > row + 1 ? "" : table.resultText(cell, column: column)
                            }
                        })
                    }
                }
            }
            if !curves.isEmpty { TestPowerChart(curves: curves, results: run.minitabTables?.first).id(run.id) }
        }
    }

    @ViewBuilder
    private var metrics: some View {
        VStack(spacing: 0) {
            ForEach(Array((run.generalLinearTablesOnly == true ? [] : run.metrics).enumerated()), id: \.offset) { index, metric in
                if index > 0 { Divider() }
                HStack(alignment: .firstTextBaseline) {
                    Text(metric.name)
                    Spacer(minLength: 16)
                    Text(metric.reportText).monospacedDigit().textSelection(.enabled)
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func optimizationCandidates(first: LinearRegressionModel) -> [LinearRegressionModel] {
        var seen = Set<String>()
        return ([first] + optimizerModels).filter { seen.insert($0.response).inserted }
    }

    private func saveNonparametricFits(_ fits: NonparametricFits) -> some View {
        Button("Сохранить оценки и остатки на лист") { addSheet(run.title, fits.worksheetColumns()) }
    }
}

private func optimizationModel(_ run: AnalysisRun) -> LinearRegressionModel? {
    guard let model = run.storedResponseSurface ?? run.storedLinearRegression ?? run.regression?.model ?? run.factorialPredictionModel,
          !model.predictors.isEmpty, model.predictors.allSatisfy({ $0.nested == nil }) else { return nil }
    return model
}

struct HistogramPlotView: View {
    let bins: [HistogramBin]
    let accent: Color

    var body: some View {
        let low = bins[0].lower, high = bins[bins.count - 1].upper
        Chart(bins) { bin in
            RectangleMark(xStart: .value("Нижняя граница", bin.lower),
                          xEnd: .value("Верхняя граница", bin.upper),
                          yStart: .value("Начало частоты", 0), yEnd: .value("Частота", bin.count))
                .foregroundStyle(accent)
        }
        .chartXScale(domain: low...high)
        .chartXAxis { Self.labels(for: bins, domain: low...high) }
        .chartYAxisLabel("Частота")
        .frame(height: 250)
        .accessibilityLabel("Гистограмма выбранного столбца")
    }

    @AxisContentBuilder
    static func labels(for bins: [HistogramBin], domain: ClosedRange<Double>) -> some AxisContent {
        let magnitude = max(abs(domain.lowerBound), abs(domain.upperBound))
        if domain.upperBound - domain.lowerBound <= magnitude / 10,
           let low = bins.first?.lower, let high = bins.last?.upper {
            // Compact scientific labels can hide the entire range after a large shift.
            let fullWidth = domain.lowerBound == low && domain.upperBound == high
            let edges = bins.count > 1 && fullWidth ? [low, bins[bins.count / 2].lower, high] : [low, high]
            AxisMarks(values: edges) { tick in
                AxisGridLine()
                AxisTick()
                if let x = tick.as(Double.self) {
                    let anchor: UnitPoint = x == low ? .topLeading : x == high ? .topTrailing : .top
                    AxisValueLabel(anchor: anchor, collisionResolution: .greedy) {
                        let format = FloatingPointFormatStyle<Double>.number.grouping(.never)
                            .precision(.significantDigits(1...17))
                        Text(x.formatted(magnitude < 1e-4 || magnitude >= 1e17
                                         ? format.notation(.scientific) : format)).fixedSize()
                    }
                }
            }
        } else {
            AxisMarks()
        }
    }
}

struct DisplayedDataTable: View {
    let table: MinitabProjectTable
    var selection: Binding<Int>? = nil
    @State private var page = 0
    @Environment(\.workspacePrintLayout) private var printLayout

    var body: some View {
        let pageSize = max(1, min(100, 2048 / max(1, table.headers.count)))
        let last = max(0, table.rows.count - 1) / pageSize
        let start = printLayout ? 0 : min(page, last) * pageSize
        let end = printLayout ? table.rows.count : min(start + pageSize, table.rows.count)
        if last > 0 && !printLayout {
            Stepper("Строки \(start + 1)–\(end) из \(table.rows.count)", value: $page, in: 0...last)
        }
        AnalysisResultsTable(header: table.headers, rows: table.rows[start..<end].map { row in
            row.map { $0 == .missing ? "*" : $0.text }
        }, selection: selection, rowOffset: start)
    }
}
