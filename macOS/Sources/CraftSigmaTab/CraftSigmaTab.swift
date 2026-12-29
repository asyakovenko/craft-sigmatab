import AppKit
import CryptoKit
import Observation
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct CraftSigmaTabApp: App {
    @NSApplicationDelegateAdaptor(TerminationDelegate.self) private var delegate
    @Environment(\.openWindow) private var presentWindow
    @AppStorage(WorkspaceToolbarLayout.storageKey) private var toolbarData = Data()
    @State private var workspace = Workspace.shared
    @State private var databaseImport: WorksheetDestination?
    @State private var externalDataImport: WorksheetDestination?
    @State private var worksheetLinks: WorksheetDestination?
    @State private var describedWorksheet: WorksheetDestination?
    @State private var preferencesDialog: PreferencesDialog?
    @State private var checkingForUpdates = false
    private var openWindow: WorkspaceDialogLauncher { .init(action: presentWindow, workspace: workspace) }
    private var toolbarLayout: WorkspaceToolbarLayout { .load(toolbarData) }

    private func checkForUpdates() async {
        guard !checkingForUpdates else { return }
        checkingForUpdates = true
        defer { checkingForUpdates = false }
        let installed = ReleaseUpdate.installedVersion(in: Bundle.main.infoDictionary) ?? ""
        let alert = NSAlert()
        do {
            let update = try await ReleaseUpdate.check(installed: installed)
            alert.informativeText = "Установлена версия " + installed + "."
            if let update {
                alert.messageText = "Доступна версия " + update.version
                alert.addButton(withTitle: "Открыть страницу выпуска")
                alert.addButton(withTitle: "Закрыть")
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(update.page)
                }
            } else {
                alert.messageText = "Обновлений нет"
                alert.runModal()
            }
        } catch {
            alert.messageText = "Не удалось проверить обновления"
            alert.informativeText = switch error {
            case ReleaseUpdate.CheckError.invalidInstalledVersion:
                "Не удалось определить номер установленной версии Craft SigmaTab."
            case ReleaseUpdate.CheckError.noCompatibleRelease:
                "В каталоге нет совместимого выпуска для этого Mac."
            case is DecodingError:
                "Не удалось прочитать каталог выпусков. Формат ответа GitHub не распознан."
            case let urlError as URLError where urlError.code == .notConnectedToInternet:
                "Проверьте подключение к интернету и повторите попытку."
            case let urlError as URLError where urlError.code == .timedOut:
                "Истекло время ожидания ответа GitHub. Повторите попытку позже."
            default:
                "Не удалось получить каталог выпусков с GitHub. Повторите попытку позже."
            }
            alert.runModal()
        }
    }

    private func showAboutPanel() {
        let release = ReleaseUpdate.installedVersion(in: Bundle.main.infoDictionary)
        let fallback = Bundle.main.bundleURL.pathExtension == "app" ? "Версия не указана" : "Техническая сборка"
        NSApp.orderFrontStandardAboutPanel(options: [.applicationVersion: release ?? fallback])
    }

    private func saveToolbarLayout(_ layout: WorkspaceToolbarLayout) {
        do { toolbarData = try JSONEncoder().encode(layout) }
        catch { workspace.error = error.localizedDescription }
    }

    private struct WorksheetDestination: Identifiable {
        let id: UUID
        let sheet: Worksheet
    }

    private enum PreferencesDialog: String, Identifiable {
        case options, profiles
        var id: String { rawValue }
    }

    var body: some Scene {
        Window("Craft SigmaTab", id: "workspace") {
            WorkspaceView(workspace: workspace)
                .onChange(of: workspace.sessionHelpRequest) { _, request in
                    if request != nil { presentWindow(id: "craft-help") }
                }
                .frame(minWidth: 930, minHeight: 580)
                .sheet(isPresented: $workspace.showsProjectDescription) {
                    if let book = workspace.project?.workbook {
                        DescriptionForm.project(book, projectURL: workspace.projectURL) { [projectID = workspace.projectID] description in
                            guard workspace.projectID == projectID else { return }
                            workspace.changeWorkbook("Описание проекта") { book in
                                book.projectDescription = description == .init() ? nil : description
                                return workspace.activeSheetID
                            }
                        }
                    }
                }
                .sheet(item: $describedWorksheet) { destination in
                    if workspace.projectID == destination.id,
                       let sheet = workspace.project?.workbook.sheets.first(where: { $0.id == destination.sheet.id }) {
                        DescriptionForm.worksheet(sheet, projectURL: workspace.projectURL) { description in
                            guard workspace.projectID == destination.id else { return }
                            workspace.editSheet(sheet.id, action: "Описание листа") { $0.sheetDescription = description }
                        }
                    }
                }
                .sheet(item: $workspace.excelImport) { workbook in
                    ExcelImportDialog(workbook: workbook, hasHeaders: workspace.preferences.textImport.hasHeaders) {
                        workspace.finishExcelImport($0, importID: workbook.id)
                    }
                }
                .sheet(item: $workspace.lockedProject) { lockedProject in
                    UnlockProjectView(workspace: workspace, lockedProject: lockedProject)
                }
                .sheet(isPresented: $workspace.showsFileSecurity) {
                    ProjectSecurityView(workspace: workspace, projectID: workspace.projectID,
                                        protection: workspace.fileProtection)
                }
                .sheet(item: $preferencesDialog) { dialog in
                    switch dialog {
                    case .options:
                        ApplicationOptionsView(initial: workspace.preferences) { edits in
                            var profiles = workspace.preferenceProfiles
                            try profiles.applyOptions(edits)
                            try workspace.savePreferenceProfiles(profiles)
                        }
                    case .profiles:
                        ManageProfilesView(initial: workspace.preferenceProfiles) {
                            try workspace.savePreferenceProfiles($0)
                        }
                    }
                }
                .sheet(isPresented: $workspace.showsToolbarCustomization) {
                    WorkspaceToolbarCustomizationView(layout: toolbarLayout, save: saveToolbarLayout)
                }
                .sheet(item: $databaseImport) { destination in
                    DatabaseImportView(worksheet: destination.sheet.name) { columns in
                        guard workspace.projectID == destination.id else { return }
                        var firstImportedID: String?
                        workspace.changeWorkbook("Импорт из ODBC", keepSourceResult: true) { workbook in
                            guard var sheet = workbook.sheets.first(where: { $0.id == destination.sheet.id }) else {
                                return nil
                            }
                            try ODBCImport.append(columns, to: &sheet)
                            try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true,
                                                      preservingRevisionWhenPadding: true)
                            firstImportedID = sheet.columns.suffix(columns.count).first?.id
                            return sheet.id
                        }
                        if let firstImportedID {
                            workspace.columnToReveal = (destination.sheet.id, firstImportedID)
                        }
                    }
                }
                .sheet(item: $worksheetLinks) { destination in
                    WorksheetLinksView(workspace: workspace, projectID: destination.id, sheetID: destination.sheet.id,
                                       title: destination.sheet.name)
                }
                .sheet(item: $externalDataImport) { destination in
                    ExternalDataImportView(worksheet: destination.sheet.name, options: workspace.preferences.textImport) { columns, anchor, mode in
                        try workspace.transferExternalData(columns, anchor: anchor, mode: mode,
                                                           destination: destination.sheet, projectID: destination.id)
                    }
                }
                .sheet(isPresented: $workspace.showsRelatedDocuments) {
                    RelatedDocumentsView(documents: workspace.project?.workbook.relatedDocuments ?? [],
                                         projectURL: workspace.projectURL) { documents in
                        workspace.changeWorkbook("Связанные документы", keepSourceResult: true) { workbook in
                            workbook.relatedDocuments = documents.isEmpty ? nil : documents
                            return workspace.activeSheetID
                        }
                    }
                }
                .onOpenURL { workspace.open($0) }
                .onDisappear {
                    workspace.revokeMCPAccess()
                    workspace.stopWorksheetLinks()
                }
        }
        .defaultSize(width: 1_200, height: 750)
        .commands {
            CommandGroup(replacing: .newItem) {
                Menu("Создать") {
                    Button("Проект", action: workspace.newProject)
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                        .disabled(workspace.loading)
                    Button("Лист", action: workspace.newWorksheet)
                        .keyboardShortcut("n")
                        .disabled(workspace.loading || workspace.sessionTask != nil)
                    Button("Отчёт") { workspace.addReport() }
                        .disabled(workspace.project == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Button("Открыть…", action: workspace.chooseFile)
                    .keyboardShortcut("o")
                    .disabled(workspace.loading)
                Menu("Недавние файлы") {
                    if workspace.recentFiles.isEmpty {
                        Text("Нет недавних файлов")
                    } else {
                        ForEach(workspace.recentFiles, id: \.self) { url in
                            Button(workspace.recentFileTitle(url)) { workspace.open(url) }
                                .help(url.path)
                        }
                        Divider()
                        Button("Очистить список", action: workspace.clearRecentFiles)
                    }
                }
                .disabled(workspace.loading)
                Menu("Открыть из хранилища") {
                    Button("Проект…") { workspace.chooseRepositoryFile(.project) }
                    Button("Лист…") { workspace.chooseRepositoryFile(.worksheet) }
                }
                .disabled(workspace.loading || workspace.sessionTask != nil)
                Button("Открыть пример", action: workspace.openDemo)
                    .disabled(workspace.loading)
                Button("Запрос к базе данных (ODBC)…") {
                    if let sheet = workspace.activeSheet, workspace.commitEditing() {
                        databaseImport = WorksheetDestination(id: workspace.projectID, sheet: sheet)
                    }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Выполнить сценарий Exec…", action: workspace.chooseExec)
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Divider()
                Button("Сохранить") { workspace.beginSave() }
                    .keyboardShortcut("s")
                    .disabled(workspace.project == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Сохранить как…") { workspace.beginSave(asCopy: true) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(workspace.project == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Сохранить текущий результат") {
                    Button("RTF…") { workspace.exportCurrentOutput(.rtf) }
                    Button("HTML…") { workspace.exportCurrentOutput(.html) }
                }.disabled(workspace.outputForExport == nil)
                Menu("Описание") {
                    Button("Проект…") {
                        if workspace.commitEditing() { workspace.showsProjectDescription = true }
                    }.disabled(workspace.project == nil || workspace.loading || workspace.sessionTask != nil)
                    Button("Лист…") {
                        if workspace.commitEditing(), let sheet = workspace.activeSheet {
                            describedWorksheet = .init(id: workspace.projectID, sheet: sheet)
                        }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Button("Связанные документы…") {
                    if workspace.commitEditing() { workspace.showsRelatedDocuments = true }
                }.disabled(workspace.project == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Защита файла…") {
                    if workspace.commitEditing() { workspace.showsFileSecurity = true }
                }.disabled(workspace.project == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Параметры…") { preferencesDialog = .options }
                    .keyboardShortcut(",", modifiers: .command)
                Button("Управление профилями…") { preferencesDialog = .profiles }
                Menu("Экспортировать значения листа") {
                    Button("CSV…") { workspace.exportDelimited(tabSeparated: false) }
                    Button("TSV…") { workspace.exportDelimited(tabSeparated: true) }
                }.disabled(workspace.activeSheet?.columns.isEmpty != false || workspace.loading)
                Button("Экспортировать книгу Excel…", action: workspace.exportExcelWorkbook)
                    .disabled(workspace.project?.workbook.sheets.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Button("Экспортировать лист Minitab…", action: workspace.exportMinitabWorksheet)
                    .disabled(workspace.activeSheet == nil || workspace.loading)
                Button("Экспортировать проект Minitab…", action: workspace.exportMinitabProject)
                    .disabled(workspace.project == nil || workspace.loading)
                Divider()
                Button("Выйти из Craft SigmaTab") { NSApp.terminate(nil) }
                    .disabled(workspace.loading)
            }
            CommandGroup(replacing: .printItem) {
                Button("Печать…") {
                    if workspace.commitEditing() { workspace.showsPrint = true }
                }
                .keyboardShortcut("p")
                .disabled(workspace.printTargets.isEmpty || workspace.loading || workspace.sessionTask != nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Отменить правку листа", action: workspace.undo)
                    .keyboardShortcut("z")
                    .disabled(!workspace.canUndo)
                Button("Повторить правку листа", action: workspace.redo)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!workspace.canRedo)
            }
            CommandGroup(after: .pasteboard) {
                Button("Вставить связь") {
                    Task { await workspace.pasteWorksheetLink() }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Связи листа") {
                    Button("Управление связями…") {
                        if let sheet = workspace.activeSheet, workspace.commitEditing() {
                            worksheetLinks = WorksheetDestination(id: workspace.projectID, sheet: sheet)
                        }
                    }
                    Button("Получить внешние данные…") {
                        if workspace.commitEditing(), let sheet = workspace.activeSheet {
                            externalDataImport = WorksheetDestination(id: workspace.projectID, sheet: sheet)
                        }
                    }
                    Button(WorksheetExternalCommandView.title + "…") {
                        if workspace.commitEditing() { presentWindow(id: "worksheet-external-command") }
                    }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Очистить ячейки") {
                    NSApp.sendAction(#selector(WorksheetTableView.clearCells(_:)), to: nil, from: nil)
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Удалить ячейки") {
                    NSApp.sendAction(#selector(WorksheetTableView.deleteCells(_:)), to: nil, from: nil)
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Изменить последний диалог", action: openWindow.reopen)
                    .keyboardShortcut("e", modifiers: .control)
                    .disabled(!workspace.canReopenDialog)
            }
            CommandGroup(after: .sidebar) {
                Toggle("Навигатор", isOn: Binding(
                    get: { workspace.navigatorVisible },
                    set: { visible in
                        if workspace.commitEditing() { workspace.navigatorVisible = visible }
                    }))
                    .disabled(workspace.project == nil || workspace.loading)
                Button("Команды сессии") { workspace.sessionVisible.toggle() }
                    .keyboardShortcut("k", modifiers: .control)
                    .disabled(workspace.activeSheet == nil || workspace.loading)
                Divider()
                ForEach(WorkspacePaneMode.allCases, id: \.self) { mode in
                    Button {
                        workspace.changePaneMode(mode)
                    } label: {
                        if workspace.paneMode == mode {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                    .disabled(workspace.project == nil || workspace.loading)
                }
                Divider()
                Menu("Открыть рядом") {
                    ForEach(workspace.project?.runs.filter { $0.id != workspace.activeOutput?.id } ?? []) { run in
                        Button(run.title) { workspace.openBeside(run.id) }
                    }
                }
                .disabled(workspace.loading || (workspace.project?.runs.count ?? 0) < 2)
                Button("Переместить активный результат вправо") { workspace.moveActiveOutput(toRight: true) }
                    .disabled(!workspace.canMoveActiveOutput(toRight: true))
                Button("Переместить активный результат влево") { workspace.moveActiveOutput(toRight: false) }
                    .disabled(!workspace.canMoveActiveOutput(toRight: false))
                Button("Показать один результат", action: workspace.unsplitOutputs)
                    .disabled(workspace.paneMode == .dataOnly || workspace.comparedOutput == nil)
                Divider()
                Button("Масштаб…") {
                    let target = workspace.activeDisplay
                    if workspace.commitEditing() { workspace.zoomTarget = target }
                }
                    .disabled(workspace.activeDisplay == nil)
            }
            CommandMenu("Агенты") {
                Button("Поделиться листом…", action: workspace.chooseMCPAccess)
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Копировать настройки MCP", action: workspace.copyMCPConfiguration)
                    .disabled(workspace.mcpGrant == nil)
                Button("Отозвать доступ", action: workspace.revokeMCPAccess)
                    .disabled(workspace.mcpGrant == nil)
            }
            CommandMenu("Статистика") {
                Menu("Основные статистики") {
                    Button(StoredStatisticsDialog.displayTitle + "…") {
                        if workspace.commitEditing() { openWindow(id: "display-statistics") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    Button(StoredStatisticsDialog.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "store-statistics") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    Button(PoissonGoodness.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "poisson-goodness") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    Button("Графическая сводка…") {
                        if workspace.commitEditing() { openWindow(id: "graphical-summary") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Menu("Регрессия") {
                    Menu("Регрессия") {
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-linear") } }
                        Button("Факторные графики…") { if workspace.commitEditing() { openWindow(id: "regression-factorial-plots") } }
                        Button(ContourPlot.title + "…") { if workspace.commitEditing() { openWindow(id: "RMCONTOUR-linear") } }
                        Button(ScatterPlot3D.surfaceTitle + "…") { if workspace.commitEditing() { openWindow(id: "MSURFACE-linear") } }
                        Button(OverlaidContour.title + "…") { if workspace.commitEditing() { openWindow(id: "MOVERCONT") } }
                        Button(ResponseOptimizer.title + "…") { if workspace.commitEditing() { openWindow(id: "MMOPT-linear") } }
                    }
                    Menu("Бинарная логистическая регрессия") {
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-binary") } }
                        Button(ContourPlot.title + "…") { if workspace.commitEditing() { openWindow(id: "RMCONTOUR-binary") } }
                        Button(ScatterPlot3D.surfaceTitle + "…") { if workspace.commitEditing() { openWindow(id: "MSURFACE-binary") } }
                        Button(ResponseOptimizer.title + "…") { if workspace.commitEditing() { openWindow(id: "MMOPT-binary") } }
                        Button(OverlaidContour.title + "…") { if workspace.commitEditing() { openWindow(id:"MOVERCONT-binary") } }
                        Button("Факторные графики…") { if workspace.commitEditing() { openWindow(id:"regression-factorial-plots-binary") } }
                    }
                    Menu("Регрессия Пуассона") {
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-poisson") } }
                        Button(ContourPlot.title + "…") { if workspace.commitEditing() { openWindow(id: "RMCONTOUR-poisson") } }
                        Button(ScatterPlot3D.surfaceTitle + "…") { if workspace.commitEditing() { openWindow(id: "MSURFACE-poisson") } }
                        Button(ResponseOptimizer.title + "…") { if workspace.commitEditing() { openWindow(id: "MMOPT-poisson") } }
                        Button(OverlaidContour.title + "…") { if workspace.commitEditing() { openWindow(id:"MOVERCONT-poisson") } }
                        Button("Факторные графики…") { if workspace.commitEditing() { openWindow(id:"regression-factorial-plots-poisson") } }
                    }
                    Menu("Исследование стабильности") {
                        Button(StabilityWorksheetDialog.title + "…") { if workspace.commitEditing() { openWindow(id: "SSWORKSHEET") } }
                        Button("Исследование стабильности…") { if workspace.commitEditing() { openWindow(id: "SHELFLIFE") } }
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "stability-predict") } }
                            .disabled(workspace.stabilityRuns.isEmpty)
                    }
                    Button(OrdinalLogistic.title + "…") { if workspace.commitEditing() { openWindow(id: "OLOGISTIC") } }
                    Button(NominalLogistic.title + "…") { if workspace.commitEditing() { openWindow(id: "NLOGISTIC") } }
                    Button(NonlinearRegression.title + "…") { if workspace.commitEditing() { openWindow(id: "NLINEAR") } }
                    Button(PartialLeastSquares.title + "…") { if workspace.commitEditing() { openWindow(id: "PLS") } }
                    Button(OrthogonalRegression.title + "…") { if workspace.commitEditing() { openWindow(id: "OREG") } }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Надёжность и выживаемость") {
                    Menu("Анализ распределения") {
                        ForEach(ReliabilityDataDefinition.Procedure.allCases) { procedure in
                            Button(procedure.title + "…") {
                                if workspace.commitEditing() { openWindow(id: "reliability-distribution", value: procedure) }
                            }
                        }
                    }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Дисперсионный анализ") {
                    Button(AnalysisOfMeans.title + "…") { if workspace.commitEditing() { openWindow(id: "ANOM") } }
                    Menu("Общая линейная модель") {
                        Button("Сравнение средних…") { if workspace.commitEditing() { openWindow(id: "compare-glm") } }
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-glm") } }
                        Button("Факторные графики…") { if workspace.commitEditing() { openWindow(id: "regression-factorial-plots-glm") } }
                        Button(ContourPlot.title + "…") { if workspace.commitEditing() { openWindow(id: "RMCONTOUR-glm") } }
                        Button(ScatterPlot3D.surfaceTitle + "…") { if workspace.commitEditing() { openWindow(id: "MSURFACE-glm") } }
                        Button(OverlaidContour.title + "…") { if workspace.commitEditing() { openWindow(id: "MOVERCONT-glm") } }
                        Button(ResponseOptimizer.title + "…") { if workspace.commitEditing() { openWindow(id: "MMOPT-glm") } }
                    }
                    Menu("Модель со смешанными эффектами") {
                        Button("Сравнение средних…") { if workspace.commitEditing() { openWindow(id: "compare-mixed") } }
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-mixed") } }
                        Button("Факторные графики…") { if workspace.commitEditing() { openWindow(id: "factorial-plots-mixed") } }
                    }
                    Button(GeneralMANOVA.title + "…") { if workspace.commitEditing() { openWindow(id: "MANOVA") } }
                    Button(BalancedANOVA.title + "…") { if workspace.commitEditing() { openWindow(id: "ANOVA") } }
                    Button(RawEffectsPlot.mainTitle + "…") { if workspace.commitEditing() { openWindow(id: "MAIN") } }
                    Button(RawEffectsPlot.interactionTitle + "…") { if workspace.commitEditing() { openWindow(id: "INTERACT") } }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Планирование экспериментов") {
                    Button(QuickDesignsDialog.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "quick-designs") }
                    }
                    Button(ModifyDesign.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "modify-design") }
                    }
                    Button(ModifyDesign.displayTitle + "…") {
                        if workspace.commitEditing() { openWindow(id: "display-design") }
                    }
                    Menu("Тагути") {
                        Button(TaguchiDesign.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "OADESIGN") }
                        }
                        Button(TaguchiAnalysis.customTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "taguchi-custom") }
                        }
                        Button(TaguchiAnalysis.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "ROBUST") }
                        }
                        Button("Прогноз по плану Тагути…") {
                            if workspace.commitEditing() { openWindow(id: "OAPREDICT") }
                        }
                    }
                    Menu("Планы смесей") {
                        Button(MixtureDesign.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "mixture-design") }
                        }
                        Button(MixtureDesign.customTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "existing-mixture-design") }
                        }
                        Button(OptimalMixtureDesign.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "OPTDES") }
                        }
                        Button(MixtureRegression.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "MIXREG") }
                        }
                        Button(MixtureGrid.Kind.simplex.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "SIMPLEX") }
                        }
                        Button(MixtureFactorialPlotsDialog.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "mixture-factorial-plots") }
                        }
                        Button(MixtureTrace.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "TRACE") }
                        }
                        Button("Контуры и поверхности смесей…") {
                            if workspace.commitEditing() { openWindow(id: "mixture-grid") }
                        }
                        Button(MixtureGrid.Kind.overlay.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "MIXOVER") }
                        }
                        Button("Оптимизация откликов смеси…") {
                            if workspace.commitEditing() { openWindow(id: "MROPT") }
                        }
                    }
                    Menu("Отсеивающие планы") {
                        Button(ExistingFactorialDesign.screeningTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "CDSD") }
                        }
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-screening") } }
                        Button(FactorialEffectsPlot.screeningTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "factorial-plots-screening") }
                        }
                        Button(ContourPlot.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "screening-contour") }
                        }
                        Button(ScatterPlot3D.surfaceTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "screening-surface") }
                        }
                        Button(OverlaidContour.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "screening-overlaid-contour") }
                        }
                        Button(ResponseOptimizer.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "MMOPT-screening") }
                        }
                    }
                    Menu("Факторные планы") {
                        Button(SplitPlotDesign.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "SPDESIGN") }
                        }
                        Button(ExistingFactorialDesign.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "custom-factorial-design") }
                        }
                        Button(OptimalFactorialDesign.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "OPTDES-factorial") }
                        }
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-factorial") } }
                        Button(FactorialCubePlot.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "factorial-cube") }
                        }
                        Button(ContourPlot.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "factorial-contour") }
                        }
                        Button(ScatterPlot3D.surfaceTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "factorial-surface") }
                        }
                        Button(OverlaidContour.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "factorial-overlaid-contour") }
                        }
                        Button(ResponseOptimizer.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "MMOPT-factorial") }
                        }
                    }
                    Menu("Поверхности отклика") {
                        Button("Прогноз…") { if workspace.commitEditing() { openWindow(id: "predict-surface") } }
                        Button(FactorialEffectsPlot.surfaceTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "factorial-plots-response-surface") }
                        }
                        Button(ContourPlot.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "response-surface-contour") }
                        }
                        Button(ScatterPlot3D.surfaceTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "response-surface-3d") }
                        }
                        Button(OverlaidContour.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "response-surface-overlaid-contour") }
                        }
                        Button(ResponseOptimizer.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "MMOPT-surface") }
                        }
                        Button(BinaryFactorialAnalysis.surfaceTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "BRSREG") }
                        }
                        Button(ExistingFactorialDesign.surfaceTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "CRSD") }
                        }
                        Button(OptimalFactorialDesign.surfaceTitle + "…") {
                            if workspace.commitEditing() { openWindow(id: "OPTDES-surface") }
                        }
                    }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Мощность и объём выборки") {
                    Button("Объём выборки для оценивания…") {
                        if workspace.commitEditing() { openWindow(id: "SSCI") }
                    }
                    Button(ToleranceSampleSize.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "SSTI") }
                    }
                    ForEach([TestPower.Method.oneZ, .oneT, .independent, .paired, .oneProportion, .proportions, .oneRate, .twoRates, .oneVariance, .twoVariances], id: \.rawValue) { method in
                        Button(method.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "POWER-" + method.rawValue) }
                        }
                    }
                    Menu("Тесты эквивалентности") {
                        ForEach(EquivalencePowerDesign.allCases, id: \.rawValue) { design in
                            Button(design.label + "…") {
                                if workspace.commitEditing() { openWindow(id: "TOST-" + design.rawValue) }
                            }
                        }
                    }
                    Button(TestPower.Method.oneWay.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "POWER-ONEWAY") }
                    }
                    ForEach(PowerDesign.allCases, id: \.rawValue) { design in
                        Button(design.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "POWER-" + design.rawValue) }
                        }
                    }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Тесты эквивалентности") {
                    Button(OneSampleEquivalence.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "TOST") }
                    }
                    Button(TwoSampleEquivalence.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "TOST-two-sample") }
                    }
                    Button(TwoSampleEquivalence.pairedTitle + "…") {
                        if workspace.commitEditing() { openWindow(id: "TOST-paired") }
                    }
                    Button(CrossoverEquivalence.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "TOST-crossover-analysis") }
                    }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Таблицы") {
                    Button(CategoricalGoodness.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "categorical-goodness") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    Button("Описательная статистика…") {
                        if workspace.commitEditing() { openWindow(id: "tabulated-statistics") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Menu("Контрольные карты") {
                    Menu("Приёмочные карты") {
                        ForEach(AcceptanceControlChart.Kind.allCases) { kind in
                            Button(kind.label + "…") {
                                if workspace.commitEditing() { openWindow(id: kind.rawValue) }
                            }
                        }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    Menu("Карты переменных для подгрупп") {
                        Button(BetweenWithinChartDialog.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "between-within-chart") }
                        }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    }
                    Menu("Карты переменных для индивидуальных наблюдений") {
                        Button(ShortRunChart.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "short-run-chart") }
                        }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    }
                    Button(ControlBoxCox.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "control-box-cox") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Menu("Инструменты качества") {
                    Button(SymmetryPlot.title + "…") {
                        if workspace.commitEditing() { openWindow(id: "symmetry-plot") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    Button(VariabilityChart.multiVariTitle + "…") {
                        if workspace.commitEditing() { openWindow(id: "multi-vari-chart") }
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    Button("Диаграмма вариабельности…") {
                        if workspace.commitEditing() { openWindow(id: "variability-chart") }
                    }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
            }
            CommandMenu("Графики") {
                Button("Конструктор графиков…") {
                    if workspace.commitEditing() { openWindow(id: "graph-builder") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading)
                Divider()
                ForEach([GraphBuilder.Kind.scatter, .binned, .matrix, .correlogram, .bubble], id: \.self) { kind in
                    Button(kind.rawValue + "…") {
                        if workspace.commitEditing() { openWindow(id: "graph-by-kind", value: kind) }
                    }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Button(WorkspaceAnalysisMethod.marginalPlot.rawValue + "…") {
                    WorkspaceToolbarRouter(workspace: workspace, openWindow: presentWindow).run(.analysis(.marginalPlot))
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Divider()
                Button(GraphBuilder.Kind.histogram.rawValue + "…") {
                    if workspace.commitEditing() { openWindow(id: "graph-by-kind", value: GraphBuilder.Kind.histogram) }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                ForEach([WorkspaceAnalysisMethod.dotPlot, .stem], id: \.self) { method in
                    Button(method.rawValue + "…") {
                        WorkspaceToolbarRouter(workspace: workspace, openWindow: presentWindow).run(.analysis(method))
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Button(GraphBuilder.Kind.probability.rawValue + "…") {
                    if workspace.commitEditing() { openWindow(id: "graph-by-kind", value: GraphBuilder.Kind.probability) }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                ForEach([WorkspaceAnalysisMethod.empiricalCDF, .distributionPlot], id: \.self) { method in
                    Button(method.rawValue + "…") {
                        WorkspaceToolbarRouter(workspace: workspace, openWindow: presentWindow).run(.analysis(method))
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Divider()
                ForEach([GraphBuilder.Kind.box, .interval, .individual, .line, .parallel], id: \.self) { kind in
                    Button(kind.rawValue + "…") {
                        if workspace.commitEditing() { openWindow(id: "graph-by-kind", value: kind) }
                    }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Divider()
                ForEach([GraphBuilder.Kind.bar, .heatmap, .pie, .timeSeries, .area], id: \.self) { kind in
                    Button(kind.rawValue + "…") {
                        if workspace.commitEditing() { openWindow(id: "graph-by-kind", value: kind) }
                    }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
                Divider()
                ForEach([WorkspaceAnalysisMethod.contourPlot, .scatter3D, .surfacePlot3D], id: \.self) { method in
                    Button(method.rawValue + "…") {
                        WorkspaceToolbarRouter(workspace: workspace, openWindow: presentWindow).run(.analysis(method))
                    }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                }
            }
            CommandMenu("Данные") {
                Menu("Условное форматирование") {
                    ForEach(ConditionalFormatDialog.Group.allCases, id: \.self) { group in
                        Menu(group.rawValue) {
                            ForEach(group.operations) { rule in
                                Button(rule.title + "…") {
                                    if workspace.commitEditing() { openWindow(id: "conditional-format", value: rule) }
                                }
                                .disabled(workspace.activeSheet.map { sheet in
                                    sheet.columns.contains { rule.accepts($0, in: sheet, models: workspace.project?.runs ?? []) }
                                } != true)
                            }
                        }
                    }
                    Divider()
                    Button("Управление правилами…") {
                        if workspace.commitEditing(), let sheet = workspace.activeSheet {
                            openWindow(id: "conditional-format-manage",
                                       value: ManageConditionalFormatsDialog.Request(projectID: workspace.projectID, sheetID: sheet.id))
                        }
                    }
                    .disabled(workspace.activeSheet?.columns.contains(where: \.hasConditionalFormatting) != true)
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Копировать данные") {
                    ForEach(WorksheetCopyDialog.Operation.allCases) { operation in
                        Button(operation.rawValue + "…") {
                            if workspace.commitEditing() { openWindow(id: "worksheet-copy", value: operation) }
                        }
                        .disabled(workspace.activeSheet?.displayVariables.contains {
                            $0.id.hasPrefix(operation.fromConstants ? "K" : "C")
                        } != true)
                    }
                }.disabled(workspace.loading || workspace.sessionTask != nil)
                Menu("Перекодировать") {
                    ForEach(WorksheetRecodeDialog.Output.allCases) { output in
                        Button(output.rawValue + "…") {
                            if workspace.commitEditing() { openWindow(id: "worksheet-recode", value: output) }
                        }
                    }
                    Divider()
                    Button("По таблице соответствий…") {
                        if workspace.commitEditing() { openWindow(id: "worksheet-conversion") }
                    }
                }.disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Укладка") {
                    Button("Столбцы…") {
                        if workspace.commitEditing() { openWindow(id: "stack-columns") }
                    }
                    Button("Блоки столбцов…") {
                        if workspace.commitEditing() { openWindow(id: "stack-blocks") }
                    }
                    Button("Строки…") {
                        if workspace.commitEditing() { openWindow(id: "stack-rows") }
                    }
                }.disabled(workspace.activeSheet?.columns.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Button("Разложить по столбцам…") {
                    if workspace.commitEditing() { openWindow(id: "unstack") }
                }.disabled(workspace.activeSheet?.columns.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Menu("Объединить листы по столбцам") {
                    Button("Расположить рядом…") {
                        if workspace.commitEditing() { openWindow(id: "side-by-side") }
                    }
                    Button("Сопоставить значения…") {
                        if workspace.commitEditing() { openWindow(id: "merge-sheets") }
                    }
                }.disabled((workspace.project?.workbook.sheets.count ?? 0) < 2 || workspace.loading || workspace.sessionTask != nil)
                Button("Объединить листы по строкам…") {
                    if workspace.commitEditing() { openWindow(id: "stack-sheets") }
                }.disabled((workspace.project?.workbook.sheets.count ?? 0) < 2 || workspace.loading || workspace.sessionTask != nil)
                Button("Отобрать строки в новый лист…") {
                    if workspace.commitEditing() { openWindow(id: "subset-data") }
                }
                .disabled(workspace.activeSheet?.columns.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Button("Разделить лист…") {
                    if workspace.commitEditing() { openWindow(id: "split-data") }
                }
                .disabled(workspace.activeSheet?.columns.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Button("Сортировать…") {
                    if workspace.commitEditing() { openWindow(id: "sort-data") }
                }
                .disabled(workspace.activeSheet?.columns.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Button("Ранжировать…") {
                    if workspace.commitEditing() { openWindow(id: "rank-data") }
                }
                .disabled(workspace.activeSheet?.columns.contains(where: { $0.kind == .numeric }) != true || workspace.loading || workspace.sessionTask != nil)
                Menu("Дата и время") {
                    Button("Округлить дату и время…") {
                        if workspace.commitEditing() { openWindow(id: "round-date") }
                    }
                    Button("Извлечь в числа…") {
                        if workspace.commitEditing() { openWindow(id: "extract-date-number") }
                    }
                    Button("Извлечь в текст…") {
                        if workspace.commitEditing() { openWindow(id: "extract-date-text") }
                    }
                }.disabled(workspace.activeSheet?.columns.contains(where: { $0.kind == .dateSerial && $0.dateDisplay != .elapsedHours && $0.dateDisplay != .elapsedMinutes }) != true || workspace.loading || workspace.sessionTask != nil)
                Button("Соединить текстовые столбцы…") {
                    if workspace.commitEditing() { openWindow(id: "concatenate-data") }
                }
                .disabled((workspace.activeSheet?.columns.filter { $0.kind == .text }.count ?? 0) < 2 || workspace.loading || workspace.sessionTask != nil)
                Button("Удалить переменные…") {
                    if workspace.commitEditing() { openWindow(id: "erase-variables") }
                }
                .disabled(workspace.activeSheet?.displayVariables.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Button("Показать данные…") {
                    if workspace.commitEditing() { openWindow(id: "display-data") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
            CommandMenu("Вычисления") {
                Button("Назначить формулу столбцу…") {
                    if workspace.commitEditing() { openWindow(id: "assign-column-formula") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Калькулятор…") {
                    if workspace.commitEditing() { openWindow(id: "calculator") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Статистика столбца…") {
                    if workspace.commitEditing() { openWindow(id: "column-statistics") }
                }
                .disabled(workspace.activeSheet?.columns.contains(where: { $0.kind == .numeric }) != true || workspace.loading || workspace.sessionTask != nil)
                Button("Статистика строк…") {
                    if workspace.commitEditing() { openWindow(id: "row-statistics") }
                }
                .disabled(workspace.activeSheet?.columns.contains(where: { $0.kind == .numeric }) != true || workspace.loading || workspace.sessionTask != nil)
                Button("Стандартизировать…") {
                    if workspace.commitEditing() { openWindow(id: "standardize") }
                }
                .disabled(workspace.activeSheet?.columns.contains(where: { $0.kind == .numeric }) != true || workspace.loading || workspace.sessionTask != nil)
                Button("Начальное число генератора…") {
                    if workspace.commitEditing() { openWindow(id: "random-data", value: RandomDataDialog.Mode.base) }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Случайные данные") {
                    Button("Выборка из столбцов…") {
                        if workspace.commitEditing() { openWindow(id: "random-data", value: RandomDataDialog.Mode.sample) }
                    }
                    .disabled(workspace.activeSheet?.visibleColumns.contains { $0.dataRowCount > 0 } != true)
                    Divider()
                    ForEach(RandomDataDistribution.allCases, id: \.self) { distribution in
                        Button(distribution.title + "…") {
                            if workspace.commitEditing() {
                                openWindow(id: "random-data", value: RandomDataDialog.Mode.generate(distribution))
                            }
                        }
                    }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Выборка из столбцов…") {
                    if workspace.commitEditing() { openWindow(id: "random-data", value: RandomDataDialog.Mode.sample) }
                }
                .disabled(workspace.activeSheet?.visibleColumns.contains { $0.dataRowCount > 0 } != true
                          || workspace.loading || workspace.sessionTask != nil)
                Menu("Повторные выборки") {
                    ForEach(ResamplingMethod.allCases, id: \.self) { method in
                        Button(method.title + "…") {
                            if workspace.commitEditing() { openWindow(id: "resampling", value: method) }
                        }
                    }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Распределения вероятностей") {
                    ForEach(ContinuousDistribution.allCases, id: \.self) { distribution in
                        Button(distribution.title + "…") {
                            if workspace.commitEditing() { openWindow(id: distribution.rawValue.lowercased() + "-distribution") }
                        }
                        .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    }
                }
                Menu("Создать данные по шаблону") {
                    ForEach(PatternForm.allCases, id: \.self) { form in
                        Button(form.title + "…") {
                            if workspace.commitEditing() { openWindow(id: form.rawValue) }
                        }
                        .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                    }
                }
                Button("Создать сетку координат…") {
                    if workspace.commitEditing() { openWindow(id: "mesh-data") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Создать индикаторные переменные…") {
                    if workspace.commitEditing() { openWindow(id: "indicator-variables") }
                }
                .disabled(workspace.activeSheet?.columns.isEmpty != false || workspace.loading || workspace.sessionTask != nil)
                Menu("Матрицы") {
                    ForEach(MatrixOperation.allCases, id: \.self) { operation in
                        Button(operation.title + "…") {
                            if workspace.commitEditing() { openWindow(id: operation.rawValue) }
                        }
                        .disabled(!operation.available(in: workspace.activeSheet) || workspace.loading || workspace.sessionTask != nil)
                    }
                }
                Divider()
                Toggle("Пересчитывать формулы автоматически", isOn: Binding(
                    get: { workspace.project?.workbook.usesManualFormulas != true },
                    set: { workspace.runSession($0 ? "CFAUTOMATICALLY" : "CFMANUALLY", action: "Режим пересчёта формул") }
                ))
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button("Пересчитать формулы во всех листах") {
                    workspace.runSession("CFNOW", action: "Пересчитать формулы")
                }
                .disabled(workspace.project?.workbook.usesManualFormulas != true || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("О приложении «Craft SigmaTab»", action: showAboutPanel)
            }
            WorkspaceToolbarCommands(workspace: workspace, openWindow: presentWindow)
            CommandGroup(replacing: .help) {
                Button("Справка Craft SigmaTab") { presentWindow(id: "craft-help") }
                    .keyboardShortcut(KeyEquivalent("\u{F704}"), modifiers: .shift) // Shift-F1
                Button("Сообщить о проблеме") { presentWindow(id: "craft-report-problem") }
                Button("Проверить обновления…") {
                    Task { await checkForUpdates() }
                }
                .disabled(checkingForUpdates)
                Button("О приложении «Craft SigmaTab»", action: showAboutPanel)
            }
            CommandMenu("Прогнозная аналитика") {
                Button(PredictiveResponseOptimizer.title + "…") { presentWindow(id: "GOPT") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu("Автоматическое машинное обучение") {
                    Button(AutomaticRegression.title + "…") { presentWindow(id: "ATREGRESS") }
                    Button(AutomaticClassification.title + "…") { presentWindow(id: "ATCLASS") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(CARTRegression.classificationTitle + "…") { presentWindow(id: "CTREE") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(CARTRegression.title + "…") { presentWindow(id: "RTREE") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu(TreeNetRegression.menuTitle) {
                    Button("Построить модель…") { presentWindow(id: "BRTREE") }
                    Button("Отбор предикторов…") { presentWindow(id: "BRTREE-predictors") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(RandomForestClassification.menuTitle + "…") { presentWindow(id: "RCFOREST") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(RandomForestRegression.menuTitle + "…") { presentWindow(id: "RRFOREST") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(MARSRegression.title + "…") { presentWindow(id: "MARS") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Menu(TreeNetClassification.menuTitle) {
                    Button("Построить модель…") { presentWindow(id: "BCTREE") }
                    Button("Отбор предикторов…") { presentWindow(id: "BCTREE-predictors") }
                }
                .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
            CommandMenu("Помощник") {
                Button(AssistantMSA.title + "…") { presentWindow(id: "assistant-msa") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(AssistantCapability.title + "…") { presentWindow(id: "assistant-capability") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(AssistantCapabilityComparison.title + "…") { presentWindow(id: "assistant-capability-comparison") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(AssistantControlComparison.title + "…") { presentWindow(id: "assistant-control-comparison") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(AssistantMonitoringCharts.title + "…") { presentWindow(id: "assistant-monitoring-charts") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(AssistantGraphicalAnalysis.title + "…") { presentWindow(id: "assistant-graphical-analysis") }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                Button(AssistantHypothesis.title + "…") { presentWindow(id: "assistant-hypothesis-tests") }
                Button(AssistantRegression.title + "…") { presentWindow(id: "assistant-regression") }
                Menu("Планирование экспериментов") {
                    Button("Создать план…") { presentWindow(id: "assistant-doe-plan") }
                    Button("Анализ и интерпретация…") { presentWindow(id: "assistant-doe-analysis") }
                }
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        Window("Справка Craft SigmaTab", id: "craft-help") {
            CraftHelpView()
        }
        .defaultPosition(.center)
        Window("Сообщить о проблеме", id: "craft-report-problem") {
            CraftSupportLinks()
                .fixedSize()
                .padding()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(WorksheetExternalCommandView.title, id: "worksheet-external-command") {
            WorksheetExternalCommandView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(PredictiveResponseOptimizer.title, id: "GOPT") {
            PredictiveOptimizerWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(AutomaticRegression.title, id: "ATREGRESS") {
            AutomaticRegressionWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(AutomaticClassification.title, id: "ATCLASS") {
            AutomaticRegressionWindow(workspace: workspace, classification: true)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(CARTRegression.title, id: "RTREE") {
            CARTRegressionWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(CARTRegression.classificationTitle, id: "CTREE") {
            CARTRegressionWindow(workspace: workspace, classification: true)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(TreeNetRegression.menuTitle, id: "BRTREE") {
            TreeNetRegressionWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(TreeNetRegression.predictorMenuTitle, id: "BRTREE-predictors") {
            TreeNetRegressionWindow(workspace: workspace, discoversPredictors: true)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(RandomForestClassification.menuTitle, id: "RCFOREST") {
            TreeNetRegressionWindow(workspace: workspace, classification: true, forest: true)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(RandomForestRegression.menuTitle, id: "RRFOREST") {
            TreeNetRegressionWindow(workspace: workspace, forest: true)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(MARSRegression.title, id: "MARS") {
            MARSRegressionWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(TreeNetClassification.menuTitle, id: "BCTREE") {
            TreeNetRegressionWindow(workspace: workspace, classification: true)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window(TreeNetClassification.predictorMenuTitle, id: "BCTREE-predictors") {
            TreeNetRegressionWindow(workspace: workspace, discoversPredictors: true, classification: true)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(AssistantMSA.title, id: "assistant-msa") {
            AssistantMSAWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        Window(AssistantCapability.title, id: "assistant-capability") {
            AssistantCapabilityWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        Window(AssistantCapabilityComparison.title, id: "assistant-capability-comparison") {
            AssistantCapabilityWindow(workspace: workspace, comparison: true)
        }
        .windowResizability(.contentSize)
        Window(AssistantControlComparison.title, id: "assistant-control-comparison") {
            AssistantControlComparisonWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        Window(AssistantMonitoringCharts.title, id: "assistant-monitoring-charts") {
            AssistantMonitoringChartsWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        Window(AssistantGraphicalAnalysis.title, id: "assistant-graphical-analysis") {
            AssistantGraphicalAnalysisWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        Window(AssistantDOEAnalysis.title, id: "assistant-doe-analysis") {
            AssistantDOEAnalysisWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(AssistantDOEPlan.title, id: "assistant-doe-plan") {
            AssistantDOEPlanWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(AssistantRegression.title, id: "assistant-regression") {
            AssistantRegressionWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(AssistantHypothesis.title, id: "assistant-hypothesis-tests") {
            AssistantHypothesisWindow(workspace: workspace)
        }
        .windowResizability(.contentSize)
        Window("Удалить переменные", id: "erase-variables") {
            WorksheetVariablesDialog(workspace: workspace, erase: true)
        }
        .windowResizability(.contentSize)
        Window("Показать данные", id: "display-data") {
            WorksheetVariablesDialog(workspace: workspace, erase: false)
        }
        .windowResizability(.contentSize)
        matrixWindow(.importFile)
        matrixWindow(.transpose)
        matrixWindow(.invert)
        matrixWindow(.define)
        matrixWindow(.diagonal)
        matrixWindow(.eigen)
        matrixWindow(.arithmetic)
        Window("Создать сетку координат", id: "mesh-data") { MeshDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Создать индикаторные переменные", id: "indicator-variables") { IndicatorDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Уложить столбцы", id: "stack-columns") { StackColumnsDialog(workspace: workspace, blocks: false) }
            .windowResizability(.contentSize)
        Window("Уложить блоки столбцов", id: "stack-blocks") { StackColumnsDialog(workspace: workspace, blocks: true) }
            .windowResizability(.contentSize)
        Window("Сопоставить значения", id: "merge-sheets") { MergeWorksheetsDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Расположить листы рядом", id: "side-by-side") { StackWorksheetsDialog(workspace: workspace, sideBySide: true) }
            .windowResizability(.contentSize)
        Window("Объединить листы по строкам", id: "stack-sheets") { StackWorksheetsDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Разложить по столбцам", id: "unstack") { UnstackDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Уложить строки", id: "stack-rows") { StackRowsDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Отбор строк", id: "subset-data") { SubsetDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Разделить лист", id: "split-data") { SplitDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Сортировать лист", id: "sort-data") { SortDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Ранжировать", id: "rank-data") { RankDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Соединить текстовые столбцы", id: "concatenate-data") { ConcatenateDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Округлить дату и время", id: "round-date") { RoundDateDialog(workspace: workspace) }
            .windowResizability(.contentSize)
        Window("Извлечь в числа", id: "extract-date-number") { ExtractDateDialog(workspace: workspace, numeric: true) }
            .windowResizability(.contentSize)
        Window("Извлечь в текст", id: "extract-date-text") { ExtractDateDialog(workspace: workspace, numeric: false) }
            .windowResizability(.contentSize)
        patternWindow(.simple)
        patternWindow(.numbers)
        patternWindow(.text)
        patternWindow(.calendar)
        patternWindow(.dates)
        Window("Статистика столбца", id: "column-statistics") {
            WorksheetStatisticsDialog(workspace: workspace, byRow: false)
        }
        .windowResizability(.contentSize)
        Window("Статистика строк", id: "row-statistics") {
            WorksheetStatisticsDialog(workspace: workspace, byRow: true)
        }
        .windowResizability(.contentSize)
        distributionWindow(.normal)
        distributionWindow(.uniform)
        distributionWindow(.triangular)
        distributionWindow(.exponential)
        distributionWindow(.logistic)
        distributionWindow(.discrete)
        distributionWindow(.integer)
        distributionWindow(.geometric)
        distributionWindow(.negativeBinomial)
        distributionWindow(.hypergeometric)
        distributionWindow(.binomial)
        distributionWindow(.poisson)
        distributionWindow(.beta)
        distributionWindow(.student)
        distributionWindow(.fisher)
        distributionWindow(.chiSquare)
        distributionWindow(.gamma)
        distributionWindow(.weibull)
        distributionWindow(.lognormal)
        distributionWindow(.loglogistic)
        distributionWindow(.laplace)
        distributionWindow(.cauchy)
        distributionWindow(.largestExtreme)
        distributionWindow(.smallestExtreme)
        Window("Прогноз для исследования стабильности", id: "stability-predict") {
            StabilityPredictionDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Исследование стабильности", id: "SHELFLIFE") {
            StabilityStudyDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(StabilityWorksheetDialog.title, id: "SSWORKSHEET") {
            StabilityWorksheetDialog(workspace: workspace)
                .id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window("Контурный график регрессии", id: "RMCONTOUR-linear") {
            OverlaidContourDialog(workspace: workspace, family: .linear, mode: .contour)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Трёхмерная поверхность регрессии", id: "MSURFACE-linear") {
            OverlaidContourDialog(workspace: workspace, family: .linear, mode: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Оптимизация отклика регрессии", id: "MMOPT-linear") {
            RegressionOptimizerWindow(workspace: workspace, family: .linear, windowID: "MMOPT-linear")
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OverlaidContour.title + " · Линейная регрессия", id: "MOVERCONT") {
            OverlaidContourDialog(workspace:workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Наложенная контурная диаграмма вероятностей",id:"MOVERCONT-binary") {
            OverlaidContourDialog(workspace:workspace,family:.binary)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Наложенная контурная диаграмма Пуассона",id:"MOVERCONT-poisson") {
            OverlaidContourDialog(workspace:workspace,family:.poisson)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Наложенная контурная диаграмма общей линейной модели", id: "MOVERCONT-glm") {
            OverlaidContourDialog(workspace: workspace, family: .generalLinear)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Контурный график вероятностей", id: "RMCONTOUR-binary") {
            OverlaidContourDialog(workspace: workspace, family: .binary, mode: .contour)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Контурный график регрессии Пуассона", id: "RMCONTOUR-poisson") {
            OverlaidContourDialog(workspace: workspace, family: .poisson, mode: .contour)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Контурный график общей линейной модели", id: "RMCONTOUR-glm") {
            OverlaidContourDialog(workspace: workspace, family: .generalLinear, mode: .contour)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Трёхмерная поверхность вероятностей", id: "MSURFACE-binary") {
            OverlaidContourDialog(workspace: workspace, family: .binary, mode: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Трёхмерная поверхность регрессии Пуассона", id: "MSURFACE-poisson") {
            OverlaidContourDialog(workspace: workspace, family: .poisson, mode: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Трёхмерная поверхность общей линейной модели", id: "MSURFACE-glm") {
            OverlaidContourDialog(workspace: workspace, family: .generalLinear, mode: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Оптимизация вероятностей", id: "MMOPT-binary") {
            RegressionOptimizerWindow(workspace: workspace, family: .binary, windowID: "MMOPT-binary")
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        Window("Оптимизация отклика Пуассона", id: "MMOPT-poisson") {
            RegressionOptimizerWindow(workspace: workspace, family: .poisson, windowID: "MMOPT-poisson")
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        Window("Факторные графики",id:"regression-factorial-plots") {
            RegressionFactorialPlotsDialog(workspace:workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Оптимизация отклика общей линейной модели", id: "MMOPT-glm") {
            RegressionOptimizerWindow(workspace: workspace, family: .generalLinear, windowID: "MMOPT-glm")
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Факторные графики вероятностей", id: "regression-factorial-plots-binary") {
            RegressionFactorialPlotsDialog(workspace: workspace, family: .binary)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Факторные графики регрессии Пуассона", id: "regression-factorial-plots-poisson") {
            RegressionFactorialPlotsDialog(workspace: workspace, family: .poisson)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Регрессия", id: "predict-linear") {
            SavedModelWindow(workspace: workspace, task: .predict(.linear))
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Бинарная логистическая регрессия", id: "predict-binary") {
            SavedModelWindow(workspace: workspace, task: .predict(.binary))
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Регрессия Пуассона", id: "predict-poisson") {
            SavedModelWindow(workspace: workspace, task: .predict(.poisson))
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Общая линейная модель", id: "predict-glm") {
            SavedModelWindow(workspace: workspace, task: .predict(.generalLinear))
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Смешанные эффекты", id: "predict-mixed") {
            SavedModelWindow(workspace: workspace, task: .predictMixed)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Отсеивающий план", id: "predict-screening") {
            SavedModelWindow(workspace: workspace, task: .predict(.definitiveScreening))
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Факторный план", id: "predict-factorial") {
            SavedModelWindow(workspace: workspace, task: .predictFactorial)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Прогноз · Поверхность отклика", id: "predict-surface") {
            SavedModelWindow(workspace: workspace, task: .predict(.responseSurface))
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Сравнение средних · Общая линейная модель", id: "compare-glm") {
            SavedModelWindow(workspace: workspace, task: .compareGLM)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Сравнение средних · Модель со смешанными эффектами", id: "compare-mixed") {
            SavedModelWindow(workspace: workspace, task: .compareMixed)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Факторные графики общей линейной модели", id: "regression-factorial-plots-glm") {
            RegressionFactorialPlotsDialog(workspace: workspace, family: .generalLinear)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Факторные графики модели со смешанными эффектами", id: "factorial-plots-mixed") {
            RegressionFactorialPlotsDialog(workspace: workspace, mixedEffects: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(QuickDesignsDialog.title, id: "quick-designs") {
            QuickDesignsDialog(workspace: workspace)
                .id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window(ExistingFactorialDesign.title, id: "custom-factorial-design") {
            ExistingFactorialDesignDialog(workspace: workspace).id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(TaguchiDesign.title, id: "OADESIGN") {
            TaguchiDesignDialog(workspace: workspace).id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window(TaguchiAnalysis.customTitle, id: "taguchi-custom") {
            TaguchiAnalysisDialog(mode: .define, workspace: workspace).id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window(TaguchiAnalysis.title, id: "ROBUST") {
            TaguchiAnalysisDialog(mode: .analyze, workspace: workspace).id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window("Прогноз по плану Тагути", id: "OAPREDICT") {
            TaguchiAnalysisDialog(mode: .predict, workspace: workspace).id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window(MixtureDesign.title, id: "mixture-design") {
            MixtureDesignDialog(workspace: workspace)
                .id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window(MixtureDesign.customTitle, id: "existing-mixture-design") {
            ExistingMixtureDesignDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OptimalMixtureDesign.title, id: "OPTDES") {
            OptimalMixtureDesignDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OptimalFactorialDesign.title, id: "OPTDES-factorial") {
            OptimalMixtureDesignDialog(workspace: workspace, family: .factorial)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(FactorialCubePlot.title, id: "factorial-cube") {
            FactorialCubePlotDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ContourPlot.title + " · Факторный план", id: "factorial-contour") {
            OverlaidContourDialog(workspace: workspace, family: .factorial, mode: .contour)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ScatterPlot3D.surfaceTitle + " · Факторный план", id: "factorial-surface") {
            OverlaidContourDialog(workspace: workspace, family: .factorial, mode: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OverlaidContour.title + " · Факторный план", id: "factorial-overlaid-contour") {
            OverlaidContourDialog(workspace: workspace, family: .factorial)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ResponseOptimizer.title + " · Факторный план", id: "MMOPT-factorial") {
            RegressionOptimizerWindow(workspace: workspace, windowID: "MMOPT-factorial")
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ResponseOptimizer.title + " · Поверхность отклика", id: "MMOPT-surface") {
            RegressionOptimizerWindow(workspace: workspace, family: .responseSurface, windowID: "MMOPT-surface")
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ContourPlot.title + " · Поверхность отклика", id: "response-surface-contour") {
            OverlaidContourDialog(workspace: workspace, family: .responseSurface, mode: .contour)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ScatterPlot3D.surfaceTitle + " · Поверхность отклика", id: "response-surface-3d") {
            OverlaidContourDialog(workspace: workspace, family: .responseSurface, mode: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OverlaidContour.title + " · Поверхность отклика", id: "response-surface-overlaid-contour") {
            OverlaidContourDialog(workspace: workspace, family: .responseSurface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(FactorialEffectsPlot.surfaceTitle, id: "factorial-plots-response-surface") {
            RegressionFactorialPlotsDialog(workspace: workspace, family: .responseSurface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(BinaryFactorialAnalysis.surfaceTitle, id: "BRSREG") {
            BinaryResponseSurfaceDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        WindowGroup("Анализ распределения времени до отказа", id: "reliability-distribution",
                    for: ReliabilityDataDefinition.Procedure.self) { $procedure in
            if let procedure {
                ReliabilityDataDialog(workspace: workspace, procedure: procedure)
                    .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)-\(procedure.id)")
            }
        }.windowResizability(.contentSize)
        WindowGroup("Копирование данных", id: "worksheet-copy", for: WorksheetCopyDialog.Operation.self) { $operation in
            if let operation {
                WorksheetCopyDialog(workspace: workspace, operation: operation)
                    .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)-\(operation.id)")
            }
        }.windowResizability(.contentSize)
        Window("Таблица соответствий", id: "worksheet-conversion") {
            WorksheetConversionDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        WindowGroup("Условное форматирование", id: "conditional-format", for: ConditionalFormatDialog.Operation.self) { $rule in
            if let rule {
                ConditionalFormatDialog(workspace: workspace, operation: rule)
                    .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)-\(rule.id)")
            }
        }.windowResizability(.contentSize)
        WindowGroup("Случайные данные", id: "random-data", for: RandomDataDialog.Mode.self) { $mode in
            if let mode {
                RandomDataDialog(workspace: workspace, mode: mode)
                    .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)-\(mode)")
            }
        }.windowResizability(.contentSize)
        WindowGroup("Повторные выборки", id: "resampling", for: ResamplingMethod.self) { $method in
            if let method {
                ResamplingDialog(workspace: workspace, method: method)
                    .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)-\(method)")
            }
        }.windowResizability(.contentSize)
        WindowGroup("Управление правилами", id: "conditional-format-manage", for: ManageConditionalFormatsDialog.Request.self) { $request in
            if let request, workspace.projectID == request.projectID,
               let sheet = workspace.project?.workbook.sheets.first(where: { $0.id == request.sheetID }) {
                ManageConditionalFormatsDialog(workspace: workspace, request: request, sheet: sheet)
            }
        }.windowResizability(.contentSize)
        WindowGroup("Перекодирование", id: "worksheet-recode", for: WorksheetRecodeDialog.Output.self) { $output in
            if let output {
                WorksheetRecodeDialog(workspace: workspace, output: output)
                    .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)-\(output.id)")
            }
        }.windowResizability(.contentSize)
        Window(ModifyDesign.title, id: "modify-design") {
            ModifyDesignDialog(workspace: workspace, display: false)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ModifyDesign.displayTitle, id: "display-design") {
            ModifyDesignDialog(workspace: workspace, display: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ExistingFactorialDesign.screeningTitle, id: "CDSD") {
            ExistingFactorialDesignDialog(workspace: workspace, designKind: .definitiveScreening)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(FactorialEffectsPlot.screeningTitle, id: "factorial-plots-screening") {
            RegressionFactorialPlotsDialog(workspace: workspace, family: .definitiveScreening)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ContourPlot.title + " · Отсеивающий план", id: "screening-contour") {
            OverlaidContourDialog(workspace: workspace, family: .definitiveScreening, mode: .contour)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ScatterPlot3D.surfaceTitle + " · Отсеивающий план", id: "screening-surface") {
            OverlaidContourDialog(workspace: workspace, family: .definitiveScreening, mode: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OverlaidContour.title + " · Отсеивающий план", id: "screening-overlaid-contour") {
            OverlaidContourDialog(workspace: workspace, family: .definitiveScreening)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ResponseOptimizer.title + " · Отсеивающий план", id: "MMOPT-screening") {
            RegressionOptimizerWindow(workspace: workspace, family: .definitiveScreening, windowID: "MMOPT-screening")
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(ExistingFactorialDesign.surfaceTitle, id: "CRSD") {
            ExistingFactorialDesignDialog(workspace: workspace, designKind: .responseSurface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OptimalFactorialDesign.surfaceTitle, id: "OPTDES-surface") {
            OptimalMixtureDesignDialog(workspace: workspace, family: .surface)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(MixtureRegression.title, id: "MIXREG") {
            MixtureRegressionDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(MixtureGrid.Kind.simplex.title, id: "SIMPLEX") {
            SimplexDesignPlotDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(MixtureFactorialPlotsDialog.title, id: "mixture-factorial-plots") {
            MixtureFactorialPlotsDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(MixtureTrace.title, id: "TRACE") {
            MixtureTraceDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Контуры и поверхности смесей", id: "mixture-grid") {
            MixtureGridDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(MixtureGrid.Kind.overlay.title, id: "MIXOVER") {
            MixtureGridDialog(workspace: workspace, isOverlay: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Оптимизация откликов смеси", id: "MROPT") {
            MixtureOptimizerWindow(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        Window(SplitPlotDesign.title, id: "SPDESIGN") {
            QuickDesignsDialog(workspace: workspace, splitOnly: true)
                .id(workspace.projectID)
        }.windowResizability(.contentSize)
        Window(OrdinalLogistic.title, id: "OLOGISTIC") {
            OrdinalLogisticDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(NominalLogistic.title, id: "NLOGISTIC") {
            OrdinalLogisticDialog(workspace: workspace, nominal: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(NonlinearRegression.title, id: "NLINEAR") {
            NonlinearRegressionDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(PartialLeastSquares.title, id: "PLS") {
            PartialLeastSquaresDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OrthogonalRegression.title, id: "OREG") {
            OrthogonalRegressionDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(GeneralMANOVA.title, id: "MANOVA") {
            BalancedANOVADialog(workspace: workspace, general: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(BalancedANOVA.title, id: "ANOVA") {
            BalancedANOVADialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(AnalysisOfMeans.title, id: "ANOM") {
            AnalysisOfMeansDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(OneSampleEquivalence.title, id: "TOST") {
            OneSampleEquivalenceDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(TwoSampleEquivalence.title, id: "TOST-two-sample") {
            OneSampleEquivalenceDialog(workspace: workspace, independent: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(TwoSampleEquivalence.pairedTitle, id: "TOST-paired") {
            OneSampleEquivalenceDialog(workspace: workspace, paired: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window(CrossoverEquivalence.title, id: "TOST-crossover-analysis") {
            OneSampleEquivalenceDialog(workspace: workspace, crossover: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        rawEffectsWindow(interaction: false)
        rawEffectsWindow(interaction: true)
        Window(ToleranceSampleSize.title, id: "SSTI") {
            ToleranceSampleSizeDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        Window("Объём выборки для оценивания", id: "SSCI") {
            EstimationSampleSizeDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
        powerWindow(.oneZ)
        powerWindow(.oneT)
        powerWindow(.independent)
        powerWindow(.paired)
        powerWindow(.proportions)
        powerWindow(.oneProportion)
        powerWindow(.oneRate)
        powerWindow(.twoRates)
        powerWindow(.oneVariance)
        powerWindow(.twoVariances)
        powerWindow(.oneWay)
        equivalencePowerWindow(.one)
        equivalencePowerWindow(.two)
        equivalencePowerWindow(.paired)
        equivalencePowerWindow(.crossover)
        designPowerWindow(.factorial)
        designPowerWindow(.plackettBurman)
        designPowerWindow(.general)
        acceptanceWindow(.xbarR)
        acceptanceWindow(.xbarS)
        acceptanceWindow(.imr)
        acceptanceWindow(.xbar)
        acceptanceWindow(.individuals)
        Window(BetweenWithinChartDialog.title, id: "between-within-chart") {
            BetweenWithinChartDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.defaultSize(width: 520, height: 370)
        Window(ShortRunChart.title, id: "short-run-chart") {
            ShortRunChartDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.defaultSize(width: 540, height: 400)
        Window(ControlBoxCox.title, id: "control-box-cox") {
            ControlBoxCoxDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.defaultSize(width: 470, height: 350)
        Window(SymmetryPlot.title, id: "symmetry-plot") {
            SymmetryPlotDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        .defaultSize(width: 420, height: 320)
        Window(VariabilityChart.multiVariTitle, id: "multi-vari-chart") {
            VariabilityChartDialog(workspace: workspace, multiVari: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        .defaultSize(width: 470, height: 510)
        Window("Диаграмма вариабельности", id: "variability-chart") {
            VariabilityChartDialog(workspace: workspace)
        }
        .defaultSize(width: 470, height: 510)
        Window(StoredStatisticsDialog.title, id: "store-statistics") {
            StoredStatisticsDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        .defaultSize(width: 550, height: 490)
        Window(StoredStatisticsDialog.displayTitle, id: "display-statistics") {
            StoredStatisticsDialog(workspace: workspace, displaysResults: true)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        .defaultSize(width: 550, height: 490)
        Window(CategoricalGoodness.title, id: "categorical-goodness") {
            CategoricalGoodnessDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        .windowResizability(.contentSize)
        Window(PoissonGoodness.title, id: "poisson-goodness") {
            PoissonGoodnessDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        .windowResizability(.contentSize)
        Window("Графическая сводка", id: "graphical-summary") {
            GraphicalSummaryDialog(workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }
        .defaultSize(width: 440, height: 400)
        Window("Описательная статистика", id: "tabulated-statistics") {
            if let sheet = workspace.activeSheet {
                GraphBuilderDialog(workspace: workspace, sheet: sheet, projectID: workspace.projectID, tablesOnly: true)
                    .id("\(workspace.projectID)-\(sheet.id)")
            } else {
                ContentUnavailableView("Выберите исходный лист", systemImage: "tablecells")
            }
        }
        .defaultSize(width: 1_030, height: 710)
        Window("Конструктор графиков", id: "graph-builder") {
            if let sheet = workspace.activeSheet {
                GraphBuilderDialog(workspace: workspace, sheet: sheet, projectID: workspace.projectID)
                    .id("\(workspace.projectID)-\(sheet.id)")
            } else {
                ContentUnavailableView("Выберите исходный лист", systemImage: "tablecells")
            }
        }
        .defaultSize(width: 1_030, height: 710)
        WindowGroup("График", id: "graph-by-kind", for: GraphBuilder.Kind.self) { $kind in
            if let kind, let sheet = workspace.activeSheet {
                GraphBuilderDialog(workspace: workspace, sheet: sheet, projectID: workspace.projectID, initialKind: kind)
                    .id("\(workspace.projectID)-\(sheet.id)-\(kind.rawValue)")
            } else {
                ContentUnavailableView("Выберите исходный лист", systemImage: "tablecells")
            }
        }
        .defaultSize(width: 1_030, height: 710)
        Window("Стандартизация столбцов", id: "standardize") {
            StandardizeDialog(workspace: workspace)
        }
        .windowResizability(.contentSize)
        Window("Назначить формулу столбцу", id: "assign-column-formula") {
            CalculatorDialog(workspace: workspace, columnFormula: true)
                .id("\(workspace.projectID)-\(workspace.activeSheetID ?? -1)")
        }
        .windowResizability(.contentSize)
        Window("Калькулятор", id: "calculator") {
            CalculatorDialog(workspace: workspace)
        }
        .windowResizability(.contentSize)
    }

    private func rawEffectsWindow(interaction: Bool) -> some Scene {
        Window(interaction ? RawEffectsPlot.interactionTitle : RawEffectsPlot.mainTitle, id: interaction ? "INTERACT" : "MAIN") {
            RawEffectsDialog(interaction: interaction, workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
    }

    private func equivalencePowerWindow(_ design: EquivalencePowerDesign) -> some Scene {
        Window("Мощность теста эквивалентности · " + design.label, id: "TOST-" + design.rawValue) {
            EquivalencePowerDialog(design: design, workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
    }

    private func designPowerWindow(_ design: PowerDesign) -> some Scene {
        Window(design.title, id: "POWER-" + design.rawValue) {
            DesignPowerDialog(design: design, workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
    }

    private func powerWindow(_ method: TestPower.Method) -> some Scene {
        Window(method.title, id: "POWER-" + method.rawValue) {
            TestPowerDialog(method: method, workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.windowResizability(.contentSize)
    }

    private func acceptanceWindow(_ kind: AcceptanceControlChart.Kind) -> some Scene {
        Window(kind.title, id: kind.rawValue) {
            AcceptanceControlChartDialog(kind: kind, workspace: workspace)
                .id("\(workspace.projectID)-\(workspace.activeSheet?.id ?? 0)")
        }.defaultSize(width: 540, height: 450)
    }

    private func distributionWindow(_ distribution: ContinuousDistribution) -> some Scene {
        Window(distribution.fullTitle, id: distribution.rawValue.lowercased() + "-distribution") {
            ProbabilityDistributionDialog(workspace: workspace, distribution: distribution)
        }
        .windowResizability(.contentSize)
    }

    private func patternWindow(_ form: PatternForm) -> some Scene {
        Window(form.title, id: form.rawValue) {
            PatternDialog(form: form, workspace: workspace)
        }
        .windowResizability(.contentSize)
    }

    private func matrixWindow(_ operation: MatrixOperation) -> some Scene {
        Window(operation.title, id: operation.rawValue) {
            MatrixAnalysisDialog(workspace: workspace, operation: operation)
        }
        .windowResizability(.contentSize)
    }

}

@MainActor
final class TerminationDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Workspace.shared.mayReplaceProject() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        Workspace.shared.revokeMCPAccess()
    }
}

enum Destination: Hashable, Identifiable {
    case sheet(Int)
    case result(UUID)
    case report(UUID)

    var id: Self { self }

    var isResult: Bool {
        if case .result = self { return true }
        return false
    }
}

enum WorkspacePaneMode: CaseIterable, Hashable {
    case dataAndOutput, dataOnly, outputOnly

    var title: String {
        switch self {
        case .dataAndOutput: "Данные и результаты"
        case .dataOnly: "Только данные"
        case .outputOnly: "Только результаты"
        }
    }
}

@MainActor
@Observable
final class Workspace {
    private static let preferenceProfilesKey = "sigma.preferenceProfiles.v1"
    private(set) var preferenceProfiles: PreferenceProfiles = {
        guard let data = UserDefaults.standard.data(forKey: Workspace.preferenceProfilesKey),
              let profiles = try? JSONDecoder().decode(PreferenceProfiles.self, from: data) else {
            return PreferenceProfiles()
        }
        return profiles
    }()
    var preferences: ApplicationPreferences { preferenceProfiles.effective }

    func savePreferenceProfiles(_ profiles: PreferenceProfiles) throws {
        let data = try profiles.encodedForStorage()
        UserDefaults.standard.set(data, forKey: Self.preferenceProfilesKey)
        preferenceProfiles = profiles
    }

    private func configuredDirectory(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? url : nil
    }

    static let shared = Workspace()
    private static let projectType = UTType(exportedAs: "app.craft.sigmatab.project", conformingTo: .json)
    var project: SigmaProject?
    var projectID = UUID() {
        didSet {
            if projectID != oldValue {
                pendingPaneSelection = nil
                timeSeriesCursors.removeAll()
                showsProjectDescription = false
            }
        }
    }
    private var timeSeriesCursors: [UUID: [String: Int]] = [:]
    private var brushedSelections: [Int: SessionCommands.BrushedSelection] = [:]

    func brushedRows(for sheet: Worksheet) -> IndexSet {
        guard let selection = brushedSelections[sheet.id], selection.revision == sheet.dataRevision else { return [] }
        return selection.rows
    }

    func brushRows(_ rows: IndexSet, of source: Worksheet, add: Bool) {
        guard commitEditing(), let sheet = project?.workbook.sheets.first(where: { $0.id == source.id }),
              sheet.dataRevision == source.dataRevision else { return }
        let selected = rows.intersection(IndexSet(integersIn: 1..<(sheet.rowCount + 1)))
        let next = add ? brushedRows(for: sheet).union(selected) : selected
        brushedSelections[sheet.id] = next.isEmpty ? nil : .init(revision: sheet.dataRevision, rows: next)
    }
    var mcpGrant: MCPWorkspaceGrant?
    var worksheetLinkStates: [WorksheetLinkAddress: WorksheetLinkState] = [:]
    var worksheetLinkTask: Task<Void, Never>?
    @ObservationIgnored var pendingPaneSelection: (sheetID: Int, revision: UUID?, selection: WorksheetTableView.PaneSelection)?
    @ObservationIgnored weak var worksheetLinkTable: WorksheetTableView?
    @ObservationIgnored var worksheetLinkTableOwner: (projectID: UUID, sheetID: Int)?
    @ObservationIgnored var isPastingWorksheetLink = false
    var selection: Destination? {
        didSet {
            guard case .result(let id) = selection else { return }
            if let run = project?.runs.first(where: { $0.id == id }), let sheetID = run.worksheetID,
               project?.isOutdated(run) == false, run.minitabGraphs?.contains(where: { $0.timeSeries?.sourceRows != nil }) == true {
                activeSheetID = sheetID
            }
            guard id != activeOutputID else { return }
            if id == comparedOutputID {
                comparedOutputID = activeOutputID
                activeOutputOnRight.toggle()
            }
            activeOutputID = id
        }
    }
    var paneMode = WorkspacePaneMode.dataAndOutput
    var navigatorVisible = true
    var showsPrint = false
    var zoomTarget: Destination?
    private var zoomLevels: [Destination: Int] = [:]
    private var activeOutputID: UUID?
    private var comparedOutputID: UUID?
    private(set) var activeOutputOnRight = false
    var activeSheetID: Int?
    var analysisRequest: WorkspaceAnalysisRequest?
    var worksheetToolbarRequest: WorkspaceWorksheetToolbarRequest?
    var showsToolbarCustomization = false
    var columnToReveal: (sheetID: Int, columnID: String)?
    var analysisVisible = true
    var showsProjectDescription = false
    var showsRelatedDocuments = false
    var sessionVisible = false
    var sessionInput = ""
    private(set) var sessionTask: Task<Void, Never>?
    private(set) var sessionHelpRequest: UUID?
    private(set) var sessionSummary: String?
    private(set) var sessionIssue: String?
    private var sessionWorkingDirectory: URL?
    private var sessionOutputFile: URL?
    var loading = false
    private(set) var savingProject = false
    var excelImport: ExcelWorkbook?
    private var excelImportSource: (url: URL, fromRepository: Bool, destinationID: UUID, editID: UUID)?
    var showsFileSecurity = false
    var lockedProject: LockedProject?
    private(set) var fileProtection: ProjectFileProtection?

    struct LockedProject: Identifiable {
        let id = UUID()
        let url: URL
        let data: Data
        let saveToSource: Bool
        let baseline: SigmaProject?
        let editID: UUID
    }

    private enum ProjectRead: Sendable {
        case opened(SigmaProject, digest: SHA256.Digest? = nil)
        case locked(Data)
        case excel(ExcelWorkbook)
    }

    private(set) var recentFiles = NSDocumentController.shared.recentDocumentURLs
    // A pending file dialog can outlive edits, including changes to file protection.
    private var editID = UUID()
    var dirty = false {
        didSet { if dirty { editID = UUID() } }
    }
    private var randomState: MinitabRandomState?
    var error: String?
    private(set) var projectURL: URL?
    private var projectFileDigest: SHA256.Digest?
    private let workbookUndo: UndoManager = {
        let manager = UndoManager()
        manager.levelsOfUndo = 12
        return manager
    }()

    var stabilityRuns: [AnalysisRun] {
        guard let sheet = activeSheet else { return [] }
        return project?.runs.filter {
            (($0.fixedBatchStabilityModel == true && $0.storedLinearRegression != nil) || $0.randomBatchStabilityModel != nil) &&
                $0.worksheetID == sheet.id && $0.worksheetRevision == sheet.dataRevision
        } ?? []
    }

    var activeSheet: Worksheet? {
        project?.workbook.sheets.first { $0.id == activeSheetID }
    }

    var canUndo: Bool { project != nil && !loading && workbookUndo.canUndo }
    var canRedo: Bool { project != nil && !loading && workbookUndo.canRedo }

    var activeOutput: AnalysisRun? {
        if let activeOutputID, let run = project?.runs.first(where: { $0.id == activeOutputID }) { return run }
        return project?.runs.last
    }

    var outputForExport: AnalysisRun? {
        guard !loading, case .result(let id) = activeDisplay else { return nil }
        return project?.runs.first { $0.id == id }
    }

    var activeReport: SigmaProject.Report? {
        guard case .report(let id) = selection else { return nil }
        return project?.reports.first(where: { $0.id == id })
    }

    var comparedOutput: AnalysisRun? {
        guard let comparedOutputID, comparedOutputID != activeOutput?.id else { return nil }
        return project?.runs.first { $0.id == comparedOutputID }
    }

    var activeDisplay: Destination? {
        let sheet = activeSheet.map { Destination.sheet($0.id) }
        let result = activeOutput.map { Destination.result($0.id) }
        let report = activeReport.map { Destination.report($0.id) }
        if paneMode == .outputOnly { return report ?? result }
        if paneMode == .dataOnly { return sheet }
        var focused = NSApp?.keyWindow?.firstResponder as? NSView
        if let editor = focused as? NSTextView, let delegate = editor.delegate as? NSView {
            focused = delegate
        }
        while let view = focused {
            if view is WorksheetTableView { return sheet }
            focused = view.superview
        }
        if let report { return report }
        if case .result = selection { return result ?? sheet }
        return sheet ?? result
    }

    func zoom(for destination: Destination) -> Int {
        zoomLevels[destination] ?? 100
    }

    func setZoom(_ percent: Int, for destination: Destination) {
        guard (50...400).contains(percent) else { return }
        zoomLevels[destination] = percent == 100 ? nil : percent
    }

    func changePaneMode(_ mode: WorkspacePaneMode) {
        guard commitEditing() else { return }
        guard paneMode != mode else { return }
        if paneMode != .outputOnly {
            pendingPaneSelection = nil
            if let sheet = activeSheet, let owner = worksheetLinkTableOwner,
               owner.projectID == projectID, owner.sheetID == sheet.id,
               let selection = worksheetLinkTable?.paneSelection {
                pendingPaneSelection = (sheet.id, sheet.dataRevision, selection)
            }
        }
        paneMode = mode
    }

    func openBeside(_ id: UUID) {
        guard let runs = project?.runs, runs.contains(where: { $0.id == id }),
              let other = activeOutput, other.id != id, commitEditing() else { return }
        if paneMode == .dataOnly { paneMode = .dataAndOutput }
        comparedOutputID = other.id
        activeOutputOnRight = true
        selection = .result(id)
    }

    func canMoveActiveOutput(toRight: Bool) -> Bool {
        paneMode != .dataOnly && comparedOutput != nil && activeOutputOnRight != toRight
    }

    func moveActiveOutput(toRight: Bool) {
        guard canMoveActiveOutput(toRight: toRight), commitEditing() else { return }
        activeOutputOnRight = toRight
    }

    func unsplitOutputs() {
        guard comparedOutput != nil, commitEditing() else { return }
        comparedOutputID = nil
        activeOutputOnRight = false
    }

    func recentFileTitle(_ url: URL) -> String {
        let name = url.lastPathComponent
        guard recentFiles.filter({ $0.lastPathComponent == name }).count > 1 else { return name }
        return url.path
    }

    func clearRecentFiles() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        recentFiles = NSDocumentController.shared.recentDocumentURLs
    }

    private func rememberRecentFile(_ url: URL) {
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        recentFiles = NSDocumentController.shared.recentDocumentURLs
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Открыть данные"
        panel.directoryURL = configuredDirectory(preferences.fileDirectory)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            Self.projectType, UTType(filenameExtension: "mwx") ?? .data,
            UTType(filenameExtension: "mpx") ?? .data, UTType(filenameExtension: "mpj") ?? .data,
            UTType(filenameExtension: "mtw") ?? .data, UTType(filenameExtension: "xlsx") ?? .data,
            .commaSeparatedText, .tabSeparatedText, .plainText
        ]
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func chooseRepositoryFile(_ kind: RepositoryFile) {
        guard !loading, sessionTask == nil, excelImport == nil, lockedProject == nil, !showsFileSecurity else { return }
        let destination = projectID
        let panel = NSOpenPanel()
        panel.title = kind.title
        panel.message = "Выберите файл в подключённом хранилище на боковой панели."
        panel.prompt = "Открыть"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = kind.extensions.compactMap { UTType(filenameExtension: $0) }
        let cloudStorage = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        if FileManager.default.fileExists(atPath: cloudStorage.path) { panel.directoryURL = cloudStorage }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard kind != .worksheet || projectID == destination else {
            error = "Проект назначения изменился. Выберите лист заново."
            return
        }
        open(url, from: kind)
    }

    func chooseExec() {
        guard !loading, sessionTask == nil, activeSheet != nil, commitEditing() else { return }
        let version = projectID
        let repeats = NSTextField(string: "1")
        repeats.widthAnchor.constraint(equalToConstant: 72).isActive = true
        repeats.setAccessibilityLabel("Число повторов")
        let panel = NSOpenPanel()
        panel.title = "Выполнить сценарий Exec"
        panel.prompt = "Выполнить"
        panel.allowedContentTypes = [UTType(filenameExtension: "mtb") ?? .plainText]
        panel.directoryURL = configuredDirectory(preferences.macroDirectory) ?? projectURL?.deletingLastPathComponent()
        panel.accessoryView = NSStackView(views: [NSTextField(labelWithString: "Число повторов"), repeats])
        panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK, let url = panel.url, projectID == version else { return }
        guard let count = Int(repeats.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)), count > 0 else {
            error = "Укажите целое число повторов больше нуля."
            return
        }
        let name = url.lastPathComponent
        let path = sessionWorkingDirectory == nil ? name : url.path
        guard !path.contains(where: \.isNewline) else {
            error = "Имя сценария Exec должно занимать одну строку."
            return
        }
        sessionVisible = true
        let quoted = path.replacingOccurrences(of: "\"", with: "\"\"")
        runSession("EXECUTE \"\(quoted)\" \(count).", action: "Сценарий Exec · \(name)",
                   execDirectory: url.deletingLastPathComponent())
    }

    func newProject() {
        guard !loading, mayReplaceProject() else { return }
        do {
            var workbook = Workbook(name: "Новый проект", sheets: [])
            _ = try workbook.addSheet(name: "Лист 1", enterAcross: preferences.enterAcross ?? false, columnWidth: preferences.newColumnWidth ?? 8)
            if preferences.automaticFormulas == false {
                try workbook.setFormulaCalculation(manual: true, cancellation: {})
            }
            load(SigmaProject(workbook: workbook), url: nil)
        } catch { self.error = error.localizedDescription }
    }

    func newWorksheet() {
        guard !loading, sessionTask == nil else { return }
        if project == nil { newProject(); return }
        guard commitEditing() else { return }
        changeWorkbook("Создать лист") { workbook in
            let names = Set(workbook.sheets.map { $0.name.lowercased() })
            var number = 1
            while names.contains("лист \(number)") { number += 1 }
            return try workbook.addSheet(name: "Лист \(number)", enterAcross: preferences.enterAcross ?? false, columnWidth: preferences.newColumnWidth ?? 8)
        }
    }

    func open(_ url: URL, from repository: RepositoryFile? = nil) {
        guard !loading, excelImport == nil, lockedProject == nil, !showsFileSecurity else { return }
        let extensionName = url.pathExtension.lowercased()
        if let repository, !repository.extensions.contains(extensionName) {
            error = "Выберите файл указанного типа."
            return
        }
        if repository == .worksheet {
            guard sessionTask == nil, commitEditing() else { return }
        } else {
            guard mayReplaceProject() else { return }
        }

        loading = true
        let textImport = preferences.textImport
        let name = url.deletingPathExtension().lastPathComponent
        let destination = projectID, openingEdit = editID
        excelImportSource = nil
        Task {
            defer { loading = false }
            do {
                let read: ProjectRead = try await Self.readProjectInBackground {
                    try RepositoryFile.read(url, coordinated: repository != nil) { file in
                        switch extensionName {
                        case "xlsx":
                            return .excel(try ExcelWorkbook(data: WorkbookReading.fileData(file), name: name))
                        case "csv", "tsv", "txt", "dat":
                            let book = try DelimitedWorkbook.read(WorkbookReading.fileData(file), name: name,
                                                                  tabSeparated: extensionName == "tsv", options: textImport)
                            return .opened(SigmaProject(workbook: book))
                        case "sigmatab":
                            let data = try WorkbookReading.fileData(file)
                            if ProjectFileProtection.isProtected(data) { return .locked(data) }
                            return .opened(try SigmaProject.decode(data), digest: SHA256.hash(data: data))
                        default:
                            return .opened(try WorkbookReading.openProject(file))
                        }
                    }
                }
                guard destination == projectID, repository == .worksheet || openingEdit == editID else {
                    error = "Проект изменился во время чтения файла. Сохраните изменения и откройте файл заново."
                    return
                }
                switch read {
                case .locked(let data):
                    lockedProject = LockedProject(url: url, data: data, saveToSource: repository == nil,
                                                  baseline: project, editID: openingEdit)
                case .excel(let workbook):
                    excelImport = workbook
                    excelImportSource = (url, repository != nil, destination, openingEdit)
                case .opened(let opened, let digest):
                    if repository == .worksheet {
                        try insertRepositoryWorksheets(opened)
                    } else {
                        load(opened, url: repository == nil && extensionName == "sigmatab" ? url : nil, digest: digest)
                        if repository == nil { rememberRecentFile(url) }
                    }
                }
            } catch {
                self.error = "Не удалось открыть \(url.lastPathComponent). \(error.localizedDescription)"
            }
        }
    }

    private func insertRepositoryWorksheets(_ opened: SigmaProject) throws {
        guard var book = project?.workbook else {
            load(opened, url: nil)
            return
        }
        let runs = try book.appendImportedWorksheets(from: opened)
        applyWorkbook(book, focus: book.sheets.last?.id, action: "Открытие листов из хранилища", addedRuns: runs)
    }

    nonisolated static func readProjectInBackground<Value: Sendable>(
        _ read: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let worker = Thread { continuation.resume(with: Result(catching: read)) }
            // Restoring saved models needs a larger stack than a cooperative Swift worker.
            worker.stackSize = 4 * 1024 * 1024
            worker.qualityOfService = .userInitiated
            worker.start()
        }
    }

    func unlock(_ opening: LockedProject, password: String) async throws {
        guard !loading else { throw CancellationError() }
        func checkDestination() throws {
            guard lockedProject?.id == opening.id else { throw CancellationError() }
            guard editID == opening.editID, project == opening.baseline else {
                lockedProject = nil
                error = "Текущий проект изменился. Сохраните изменения и откройте защищённый файл заново."
                throw CancellationError()
            }
        }
        try checkDestination()
        loading = true
        defer { loading = false }
        let data = opening.data
        let opened = try await Self.readProjectInBackground {
            try ProjectFileProtection.open(data, password: password)
        }
        try checkDestination()
        load(opened.project, url: opening.saveToSource ? opening.url : nil,
             protection: opened.protection, digest: SHA256.hash(data: data))
        if opening.saveToSource { rememberRecentFile(opening.url) }
    }

    func transferExternalData(_ columns: [Column], anchor: Int, mode: ExternalDataTransfer.Mode,
                              destination: Worksheet, projectID: UUID) throws {
        let sheetID = destination.id
        guard self.projectID == projectID, !loading, sessionTask == nil,
              commitEditing(), var book = project?.workbook,
              var sheet = book.sheets.first(where: { $0.id == sheetID }), sheet == destination else {
            throw SigmaError.invalid("Лист назначения изменился. Откройте перенос заново.")
        }
        try ExternalDataTransfer.apply(columns, anchor: anchor, mode: mode, to: &sheet)
        try book.replaceSheet(sheet)
        guard book != project?.workbook else { return }
        applyWorkbook(book, focus: sheetID, action: "Получение внешних данных")
        columnToReveal = (sheetID, "C\(anchor)")
    }

    func setFileProtection(_ protection: ProjectFileProtection?, for version: UUID) throws {
        guard projectID == version, project != nil, !loading, sessionTask == nil else {
            throw SigmaError.invalid("Проект изменился. Откройте защиту файла снова.")
        }
        revokeMCPAccess()
        fileProtection = protection
        dirty = true
    }

    func finishExcelImport(_ workbook: Workbook, importID: UUID) {
        guard excelImport?.id == importID, let source = excelImportSource else { return }
        excelImport = nil
        excelImportSource = nil
        guard projectID == source.destinationID, !loading, sessionTask == nil,
              source.fromRepository || source.editID == editID else {
            error = "Проект назначения изменился или занят расчётом. Откройте файл Excel заново."
            return
        }
        let opened = SigmaProject(workbook: workbook)
        do {
            if source.fromRepository {
                try insertRepositoryWorksheets(opened)
            } else {
                load(opened, url: nil)
                rememberRecentFile(source.url)
            }
        } catch { self.error = error.localizedDescription }
    }

    func openDemo() {
        guard !loading, mayReplaceProject() else { return }
        let readings = [12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.2, 12.1, 11.4, 12.6, 12.0, 11.7,
                        11.6, 11.7, 11.2, 11.5, 11.9, 11.3, 11.8, 11.4, 11.7, 11.0, 11.2, 11.6]
        let sheet = Worksheet(id: 0, name: "Замеры цикла", rowCount: readings.count, columns: [
            Column(id: "C1", name: "Цикл, мин", kind: .numeric, values: readings.map(Cell.number)),
            Column(id: "C2", name: "Смена", kind: .text, values: readings.indices.map { .text($0 < 12 ? "А" : "Б") })
        ])
        load(SigmaProject(workbook: Workbook(name: "Замеры производства", sheets: [sheet])), url: nil)
    }

    private func preparedForSaving(sheetID: Int? = nil) -> SigmaProject? {
        guard let source = project else { return nil }
        var snapshot = source
        if let sheetID {
            guard let sheet = source.workbook.sheets.first(where: { $0.id == sheetID }) else { return nil }
            snapshot.workbook.sheets = [sheet]
        }
        guard snapshot.workbook.sheets.contains(where: { $0.formulas?.isEmpty == false }) else { return snapshot }
        switch preferences.formulaSavePolicy ?? .ask {
        case .never: return snapshot
        case .always: break
        case .ask:
            let id = projectID
            let alert = NSAlert()
            alert.messageText = "Пересчитать формулы перед записью?"
            alert.informativeText = sheetID == nil
                ? "Можно обновить значения на всех листах или записать их в текущем виде."
                : "Можно обновить значения на выбранном листе или записать их в текущем виде."
            alert.addButton(withTitle: "Пересчитать")
            alert.addButton(withTitle: "Без пересчёта")
            alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
            let answer = alert.runModal()
            guard id == projectID, source == project else { return nil }
            switch answer {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: return snapshot
            default: return nil
            }
        }
        do {
            try snapshot.workbook.recalculateFormulas(cancellation: {})
            return snapshot
        } catch {
            self.error = "Не удалось пересчитать формулы. Файл не записан. \(error.localizedDescription)"
            return nil
        }
    }

    private struct SaveRequest {
        let projectID: UUID
        let baseline: SigmaProject
        let snapshot: SigmaProject
        let target: URL
        let expectedDigest: SHA256.Digest?
        let protection: ProjectFileProtection?
    }

    private func prepareSave(asCopy: Bool) -> SaveRequest? {
        guard !loading, commitEditing(), let name = project?.workbook.name else { return nil }
        let savingID = projectID
        let selected: URL
        if let projectURL, !asCopy {
            selected = projectURL
        } else {
            let panel = NSSavePanel()
            panel.title = "Сохранить проект Craft SigmaTab"
            panel.directoryURL = configuredDirectory(preferences.fileDirectory)
            panel.allowedContentTypes = [Self.projectType]
            panel.nameFieldStringValue = name + ".sigmatab"
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            selected = url
        }
        let target = selected.pathExtension.isEmpty ? selected.appendingPathExtension("sigmatab") : selected
        guard target.pathExtension.lowercased() == "sigmatab" else {
            error = "Сохранять можно только в файл .sigmatab."
            return nil
        }
        let expected: SHA256.Digest?
        if !asCopy, projectURL != nil {
            expected = projectFileDigest
        } else if target == selected, FileManager.default.fileExists(atPath: target.path) {
            do {
                _ = try RegularFileStamp(target)
                expected = SHA256.hash(data: try WorkbookReading.fileData(target))
            } catch {
                self.error = "Не удалось проверить выбранный файл. Выберите другое имя. \(error.localizedDescription)"
                return nil
            }
        } else {
            expected = nil
        }
        guard savingID == projectID, let baseline = project, let snapshot = preparedForSaving(),
              savingID == projectID, project == baseline else { return nil }
        return SaveRequest(projectID: savingID, baseline: baseline, snapshot: snapshot, target: target,
                           expectedDigest: expected, protection: fileProtection)
    }

    func beginSave(asCopy: Bool = false) {
        guard sessionTask == nil, let request = prepareSave(asCopy: asCopy) else { return }
        savingProject = true
        loading = true
        Task {
            defer { savingProject = false; loading = false }
            do {
                let file = try await Self.readProjectInBackground {
                    try request.snapshot.fileContents(protection: request.protection)
                }
                try commitSave(request, file: file)
            } catch {
                self.error = "Не удалось сохранить проект. \(error.localizedDescription)"
            }
        }
    }

    // Replacement and termination need the result before they can discard the current project.
    func save() -> Bool {
        guard let request = prepareSave(asCopy: false) else { return false }
        do {
            try commitSave(request, file: request.snapshot.fileContents(protection: request.protection))
            return true
        } catch {
            self.error = "Не удалось сохранить проект. \(error.localizedDescription)"
            return false
        }
    }

    private func commitSave(_ request: SaveRequest, file: (data: Data, compatibilityWarning: String?)) throws {
        guard projectID == request.projectID, project == request.baseline else {
            throw SigmaError.invalid("Проект изменился во время подготовки файла. Повторите сохранение.")
        }
        if let expected = request.expectedDigest {
            try Self.replaceDocument(file.data, at: request.target) { url in
                guard let stamp = try? RegularFileStamp(url),
                      let current = try? WorkbookReading.fileData(url), SHA256.hash(data: current) == expected,
                      (try? RegularFileStamp(url)) == stamp else {
                    throw SigmaError.invalid("Файл на диске изменился или недоступен. Выберите «Сохранить как…» и укажите другое имя.")
                }
            }
        } else {
            try Self.writeNewDocument(file.data, to: request.target)
        }
        if request.snapshot.workbook != request.baseline.workbook {
            let previousSelection = selection
            applyWorkbook(request.snapshot.workbook, focus: activeSheetID, action: "Пересчитать формулы перед сохранением")
            selection = previousSelection
        }
        projectURL = request.target
        projectFileDigest = SHA256.hash(data: file.data)
        dirty = false
        rememberRecentFile(request.target)
        if let warning = file.compatibilityWarning {
            let alert = NSAlert()
            alert.messageText = "Проект сохранён"
            alert.informativeText = warning
            alert.runModal()
        }
    }

    func mayReplaceProject() -> Bool {
        guard !savingProject, commitEditing() else { return false }
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Сохранить изменения в проекте?"
        alert.informativeText = "Изменения проекта ещё не записаны на диск."
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отменить")
        alert.addButton(withTitle: "Продолжить без сохранения")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func exportDelimited(tabSeparated: Bool) {
        guard !loading, commitEditing(), let id = activeSheet?.id,
              let sheet = preparedForSaving(sheetID: id)?.workbook.sheets.first else { return }
        let suffix = tabSeparated ? "tsv" : "csv"
        exportFile(name: sheet.name, suffix: suffix, title: "Экспорт листа в " + suffix.uppercased(),
                   details: ["В файл войдут заголовки и значения, включая результаты формул. Даты записываются как серийные числа."]) {
            (try DelimitedWorkbook.encode(sheet, tabSeparated: tabSeparated), nil)
        }
    }

    func exportExcelWorkbook() {
        guard !loading, sessionTask == nil, commitEditing(), let workbook = preparedForSaving()?.workbook, !workbook.sheets.isEmpty else { return }
        exportFile(name: workbook.name, suffix: "xlsx", title: "Экспорт книги Excel",
                   details: ["В книгу войдут все листы в порядке проекта, с заголовками и значениями формул."]) {
            (try ExcelWorksheetWriting.encode(workbook.sheets), nil)
        }
    }

    func exportMinitabWorksheet() {
        guard !loading, commitEditing(), let id = activeSheet?.id,
              let project = preparedForSaving(sheetID: id), let source = project.workbook.sheets.first else { return }
        do { try MinitabWorksheetWriting.validateExport(source, runs: project.runs) }
        catch { self.error = error.localizedDescription; return }
        var details = ["В файл MWX войдут столбцы и константы активного листа."]
        let sheet: Worksheet
        if let warning = TaguchiAnalysis.minitabExportWarning(for: [source]) {
            let current = self.project
            let identity = projectID
            let alert = NSAlert()
            alert.messageText = "Какие данные Тагути записать в MWX?"
            alert.informativeText = warning + "\n\n«Данные и план» сохранит лист и план эксперимента без настроек анализа Тагути. Исходный проект останется без изменений."
            alert.addButton(withTitle: "Данные и план")
            alert.addButton(withTitle: "С настройками анализа")
            alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
            let answer = alert.runModal()
            guard identity == projectID, current == self.project, activeSheet?.id == id else { return }
            switch answer {
            case .alertFirstButtonReturn:
                guard let copy = TaguchiAnalysis.designOnlyCopy(of: source) else { return }
                sheet = copy
                details.insert("Настройки анализа Тагути не войдут в эту копию MWX.", at: 0)
            case .alertSecondButtonReturn:
                sheet = source
                details.insert(warning, at: 0)
            default: return
            }
        } else {
            sheet = source
        }
        if sheet.formulas?.isEmpty == false { details.append("В файл войдут назначенные формулы, их значения и режим пересчёта.") }
        if sheet.taguchiPlan != nil { details.append("В файл войдёт план Тагути.") }
        if sheet.mixturePlan != nil { details.append("В файл войдёт план смеси листа.") }
        if sheet.factorialLayout != nil { details.append("В файл войдёт факторный план листа.") }
        if !sheet.storedMatrixIDs.isEmpty { details.append("В файл войдут числовые матрицы листа.") }
        if let plan = sheet.responseSurfacePlan {
            details.append(plan.kind == .definitiveScreening ? "В файл войдёт отсеивающий план." : "В файл войдёт план поверхности отклика.")
        }
        if project.runs.contains(where: { run in
            run.worksheetID == sheet.id && run.worksheetRevision == sheet.dataRevision &&
                (run.regression != nil || run.storedLinearRegression != nil || run.storedResponseSurface != nil || run.factorialPredictionModel != nil || run.generalizedFit != nil)
        }) {
            details.append("В файл войдут поддерживаемые сохранённые модели.")
        }
        exportFile(name: sheet.name, suffix: "mwx", title: "Экспорт листа Minitab", details: details) {
            try MinitabWorksheetWriting.fileContents(sheet, runs: project.runs, manualFormulas: project.workbook.usesManualFormulas)
        }
    }

    func exportMinitabProject() {
        guard !loading, commitEditing(), let project = preparedForSaving() else { return }
        do { try MinitabProjectWriting.validateExport(project) }
        catch { self.error = error.localizedDescription; return }
        let warning = TaguchiAnalysis.minitabExportWarning(for: project.workbook.sheets)
            ?? "Часть ранее проверенных файлов MPX открывалась в Minitab 22.6, но полная совместимость ещё не подтверждена. Сохраните также проект в формате .sigmatab."
        let contents = MinitabProjectWriting.graphSummaryWarning(for: project)
            ?? "MPX сохраняет листы, историю команд, таблицы результатов и поддерживаемые графики."
        var details = [warning, contents]
        if project.workbook.sheets.contains(where: { $0.formulas?.isEmpty == false }) {
            details.append("В файл войдут назначенные формулы, их значения и режим пересчёта.")
        }
        let matrixSheets = project.workbook.sheets.filter { !$0.storedMatrixIDs.isEmpty }.map(\.name)
        if !matrixSheets.isEmpty {
            details.append("Матрицы на листах «" + matrixSheets.joined(separator: "», «") + "» войдут в MPX.")
        }
        if project.workbook.sheets.contains(where: { $0.taguchiPlan != nil }) {
            details.append("В файл войдут планы Тагути.")
        }
        if project.workbook.sheets.contains(where: { $0.mixturePlan != nil }) {
            details.append("В файл войдут планы смесей.")
        }
        if project.workbook.sheets.contains(where: { $0.factorialLayout != nil }) {
            details.append("В файл войдут факторные планы листов.")
        }
        if project.workbook.sheets.contains(where: { $0.responseSurfacePlan != nil }) {
            details.append("В файл войдут планы поверхностей отклика и отсеивающие планы.")
        }
        if project.runs.contains(where: { run in
            !project.isOutdated(run) &&
                (run.regression != nil || run.storedLinearRegression != nil || run.storedResponseSurface != nil || run.factorialPredictionModel != nil || run.generalizedFit != nil)
        }) {
            details.append("В файл войдут поддерживаемые сохранённые модели.")
        }
        details.append("Полное содержимое проекта можно сохранить в формате Craft SigmaTab.")
        exportFile(name: project.workbook.name, suffix: "mpx", title: "Экспорт проекта Minitab", details: details) {
            try MinitabProjectWriting.fileContents(project)
        }
    }

    func fittedHistogramBars(run: AnalysisRun, index: Int, fallback: Bool) -> Bool {
        let key = FittedHistogram.barsSettingKey(runID: run.id, index: index)
        guard let data = project?.dialogSettings?[key], let value = try? JSONDecoder().decode(Bool.self, from: data) else { return fallback }
        return value
    }

    func setFittedHistogramBars(_ value: Bool, run: AnalysisRun, index: Int, projectID: UUID) {
        guard self.projectID == projectID, var project, project.runs.contains(run),
              let tables = run.minitabTables, tables.indices.contains(index),
              let plot = FittedHistogram(table: tables[index]),
              fittedHistogramBars(run: run, index: index, fallback: plot.showsBars) != value,
              let data = try? JSONEncoder().encode(value) else { return }
        let key = FittedHistogram.barsSettingKey(runID: run.id, index: index)
        var settings = project.dialogSettings ?? [:]
        settings[key] = data
        project.dialogSettings = settings
        self.project = project
        dirty = true
    }

    private func validTimeSeriesCursor(_ value: Int?, run: AnalysisRun, facet: Int, indices: [Int]) -> Bool {
        guard project?.runs.contains(run) == true, let plot = run.timeSeriesPlot,
              let panel = plot.facets.first(where: { $0.id == facet }), !indices.isEmpty,
              Set(indices).count == indices.count, indices.allSatisfy({ plot.series.indices.contains($0) }) else { return false }
        let length = plot.usesOriginalIndex ? plot.rowCount : panel.rows.count
        return value == nil || value.map { (0..<length).contains($0) } == true
    }

    func timeSeriesCursor(run: AnalysisRun, facet: Int, indices: [Int]) -> Int? {
        let value = timeSeriesCursors[run.id]?[TimeSeriesPlotView.cursorKey(facet: facet, indices: indices)]
        return validTimeSeriesCursor(value, run: run, facet: facet, indices: indices) ? value : nil
    }

    func setTimeSeriesCursor(_ value: Int?, run: AnalysisRun, facet: Int, indices: [Int], projectID: UUID) {
        guard self.projectID == projectID, validTimeSeriesCursor(value, run: run, facet: facet, indices: indices) else { return }
        let key = TimeSeriesPlotView.cursorKey(facet: facet, indices: indices)
        var saved = timeSeriesCursors[run.id] ?? [:]
        saved[key] = value
        timeSeriesCursors[run.id] = saved.isEmpty ? nil : saved
    }

    private func parallelHighlightKey(run: AnalysisRun, index: Int) -> String {
        "parallel-highlight-\(run.id.uuidString)-\(index)"
    }

    func parallelHighlight(run: AnalysisRun, index: Int) -> Int? {
        let key = parallelHighlightKey(run: run, index: index)
        guard let data = project?.dialogSettings?[key], let value = try? JSONDecoder().decode(Int.self, from: data),
              project?.runs.contains(run) == true,
              let tables = run.minitabTables, tables.indices.contains(index),
              let plot = ParallelCoordinates(table: tables[index]),
              plot.profiles.contains(where: { $0.style == value }) else { return nil }
        return value
    }

    func setParallelHighlight(_ value: Int?, run: AnalysisRun, index: Int, projectID: UUID) {
        guard self.projectID == projectID, var project, project.runs.contains(run),
              let tables = run.minitabTables, tables.indices.contains(index),
              let plot = ParallelCoordinates(table: tables[index]),
              value == nil || plot.profiles.contains(where: { $0.style == value }),
              parallelHighlight(run: run, index: index) != value else { return }
        let key = parallelHighlightKey(run: run, index: index)
        var settings = project.dialogSettings ?? [:]
        if let value {
            guard let data = try? JSONEncoder().encode(value) else { return }
            settings[key] = data
        } else {
            settings.removeValue(forKey: key)
        }
        project.dialogSettings = settings.isEmpty ? nil : settings
        self.project = project
        dirty = true
    }

    func exportCurrentOutput(_ format: ResultDocumentFormat) {
        guard commitEditing(), let run = outputForExport, let project else { return }
        let source: ResultOutputExport.Source
        if let id = run.worksheetID, !project.workbook.sheets.contains(where: { $0.id == id }) {
            source = .removed
        } else {
            source = project.isOutdated(run) ? .changed : .current
        }
        do {
            let index = run.minitabTables?.firstIndex { FittedHistogram(table: $0) != nil }
            let bars = index.flatMap { index in
                run.minitabTables.flatMap { FittedHistogram(table: $0[index]) }.map {
                    fittedHistogramBars(run: run, index: index, fallback: $0.showsBars)
                }
            }
            var highlights: [Int: Int] = [:]
            for index in run.minitabTables?.indices ?? 0..<0 {
                highlights[index] = parallelHighlight(run: run, index: index)
            }
            var rows = IndexSet()
            if case .current = source, let sheet = project.workbook.sheets.first(where: { $0.id == run.worksheetID }) {
                rows = brushedRows(for: sheet)
            }
            var cursors: [String: Int] = [:]
            if let plot = run.timeSeriesPlot {
                let charts = plot.options.layout == .overlay ? [Array(plot.series.indices)] : plot.series.indices.map { [$0] }
                for facet in plot.facets {
                    for indices in charts {
                        cursors[TimeSeriesPlotView.cursorKey(facet: facet.id, indices: indices)] = timeSeriesCursor(run: run, facet: facet.id, indices: indices)
                    }
                }
            }
            let blocks = try ResultDocumentExport.blocks(for: run, source: source, fittedHistogramBars: bars,
                                                         parallelHighlights: highlights, brushedRows: rows, timeSeriesCursors: cursors)
            exportFile(name: run.title, suffix: format.rawValue, title: "Сохранить текущий результат",
                       details: []) { (try format.encode(blocks), nil) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    static func exportTarget(_ url: URL, suffix: String) -> URL {
        let ext = url.pathExtension.lowercased()
        return ext == suffix || (suffix == "html" && ext == "htm") ? url : url.appendingPathExtension(suffix)
    }

    static func replacementStamp(at target: URL, selected: URL) throws -> RegularFileStamp? {
        // Only the exact path selected in the panel can be approved for replacement.
        guard target == selected else { return nil }
        do { return try RegularFileStamp(target) }
        catch let error as POSIXError where error.code == .ENOENT { return nil }
    }

    nonisolated static func writeDocument(_ data: Data, to target: URL, replacing expected: RegularFileStamp?) throws {
        guard let expected else { return try writeNewDocument(data, to: target) }
        try replaceDocument(data, at: target) { url in
            guard (try? RegularFileStamp(url)) == expected else {
                throw SigmaError.invalid("Файл «\(target.lastPathComponent)» изменился или недоступен. Выберите его заново или укажите другое имя.")
            }
        }
    }

    nonisolated private static func replaceDocument(_ data: Data, at target: URL, validate: (URL) throws -> Void) throws {
        var failure: NSError?
        var write: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &failure) { url in
            write = Result {
                try validate(url)
                try data.write(to: url, options: .atomic)
            }
        }
        guard let write else { throw failure ?? CocoaError(.fileWriteUnknown) }
        try write.get()
    }

    nonisolated private static func writeNewDocument(_ data: Data, to target: URL) throws {
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".sigmatab-\(UUID().uuidString).tmp")
        try data.write(to: temporary, options: .atomic)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard renamex_np(temporary.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST {
                throw SigmaError.invalid("Файл «\(target.lastPathComponent)» уже существует. Выберите его явно для замены или укажите другое имя.")
            }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private func exportFile(name: String, suffix: String, title: String, details: [String],
                            encode: @escaping @Sendable () throws -> (data: Data, compatibilityWarning: String?)) {
        let panel = NSSavePanel()
        panel.title = title
        panel.directoryURL = configuredDirectory(preferences.fileDirectory)
        panel.allowedContentTypes = [UTType(filenameExtension: suffix) ?? .data]
        panel.nameFieldStringValue = name + "." + suffix
        var notices = details
        if fileProtection != nil { notices.append("Экспортированный файл открывается без пароля.") }
        panel.message = notices.joined(separator: " ")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let target = Self.exportTarget(url, suffix: suffix)
        let expected: RegularFileStamp?
        do { expected = try Self.replacementStamp(at: target, selected: url) }
        catch {
            self.error = "Не удалось проверить файл «\(target.lastPathComponent)». Выберите другое имя. \(error.localizedDescription)"
            return
        }
        loading = true
        Task {
            defer { loading = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    let file = try encode()
                    if let warning = file.compatibilityWarning {
                        let confirmed = await MainActor.run {
                            let alert = NSAlert()
                            alert.alertStyle = .warning
                            alert.messageText = "Ограничения экспорта в " + suffix.uppercased()
                            alert.informativeText = warning
                            alert.addButton(withTitle: "Экспортировать " + suffix.uppercased())
                            alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
                            return alert.runModal() == .alertFirstButtonReturn
                        }
                        guard confirmed else { return }
                    }
                    try Self.writeDocument(file.data, to: target, replacing: expected)
                }.value
            } catch {
                self.error = "Не удалось создать файл \(suffix.uppercased()). \(error.localizedDescription)"
            }
        }
    }

    func saveResultSheet(_ name: String, _ columns: [Column]) {
        changeWorkbook("Сохранить результаты на лист") { workbook in
            let names = Set(workbook.sheets.map(\.name))
            var candidate = name
            var suffix = 2
            while names.contains(candidate) {
                candidate = "\(name) (\(suffix))"
                suffix += 1
            }
            return try workbook.addSheet(name: candidate, columns: columns)
        }
    }

    func storePrediction(_ report: GeneralizedPredictionBatch, _ statistics: Set<GeneralizedPredictionBatch.Statistic>) {
        let columnCount = project?.workbook.sheets.first(where: { $0.id == report.worksheetID })?.columns.count
        changeWorkbook("Записать прогноз на лист") { workbook in
            try workbook.storeGeneralizedPredictions(report, statistics: statistics)
            return report.worksheetID
        }
        if let sheet = activeSheet, sheet.id == report.worksheetID,
           let columnCount, sheet.columns.count > columnCount, let output = sheet.columns.last?.id {
            columnToReveal = (sheet.id, output)
        }
    }

    func addResult(_ record: AnalysisRun) {
        var run = record
        if let selection = run.automaticARIMA, selection.options.storeModel, selection.selectedRank == 1, selection.objectID == nil {
            let highest = project?.runs.compactMap { $0.automaticARIMA?.objectID }.max() ?? 0
            guard highest < Int.max else { error = "Исчерпаны номера подборов ARIMA."; return }
            run.automaticARIMA?.objectID = highest + 1
        }
        project?.runs.append(run)
        dirty = true
        selection = .result(run.id)
    }

    func openReport(_ id: UUID) {
        guard commitEditing() else { return }
        if paneMode == .dataOnly { paneMode = .dataAndOutput }
        selection = .report(id)
    }

    func addReport(with result: UUID? = nil) {
        guard let project, !loading, commitEditing() else { return }
        let items: [SigmaProject.Report.Item] = result.map { [.init(.analysis(runID: $0, caption: ""))] } ?? []
        let report = SigmaProject.Report(title: "Отчёт без названия", items: items)
        if paneMode == .dataOnly { paneMode = .dataAndOutput }
        applyReports(project.reports + [report], selection: .report(report.id), action: "Создать отчёт")
    }

    func editReport(_ id: UUID, select: Bool = false, _ edit: (inout SigmaProject.Report) -> Void) {
        guard var reports = project?.reports, let index = reports.firstIndex(where: { $0.id == id }), !loading else { return }
        edit(&reports[index])
        if select, paneMode == .dataOnly { paneMode = .dataAndOutput }
        applyReports(reports, selection: select ? .report(id) : selection, action: "Изменить отчёт")
    }

    func deleteReport(_ id: UUID) {
        guard let reports = project?.reports, !loading else { return }
        let next = selection == .report(id) ? activeSheetID.map(Destination.sheet) : selection
        applyReports(reports.filter { $0.id != id }, selection: next, action: "Удалить отчёт")
    }

    private func applyReports(_ reports: [SigmaProject.Report], selection next: Destination?, action: String) {
        guard let previous = project?.reports, reports != previous else { return }
        let previousSelection = selection
        workbookUndo.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.applyReports(previous, selection: previousSelection, action: action) }
        }
        workbookUndo.setActionName(action)
        project?.reports = reports
        selection = next
        dirty = true
    }

    func editFishbone(_ run: AnalysisRun, commands: [String], source: Worksheet) throws {
        guard !loading, commitEditing(),
              project?.workbook.sheets.first(where: { $0.id == source.id }) == source,
              project?.runs.first(where: { $0.id == run.id }) == run else {
            throw SigmaError.invalid("Лист или отчёт изменился. Откройте параметры графика ещё раз.")
        }
        let amended = try Fishbone.edit(run, commands: commands, in: source)
        replaceAnalysisRun(amended, replacing: run, action: "Изменить диаграмму Исикавы")
    }

    func annotateFishbone(_ run: AnalysisRun, ellipses: [Fishbone.Ellipse]) throws {
        guard !loading, project?.runs.first(where: { $0.id == run.id }) == run else {
            throw SigmaError.invalid("Отчёт диаграммы изменился.")
        }
        replaceAnalysisRun(try Fishbone.annotate(run, with: ellipses), replacing: run, action: "Изменить диаграмму Исикавы")
    }

    func predictOptimizerSettings(_ settings: [Cell], runID: UUID) throws {
        guard !loading, sessionTask == nil, commitEditing(), let project,
              let run = project.runs.first(where: { $0.id == runID }) else {
            throw SigmaError.invalid("Отчёт оптимизации недоступен.")
        }
        let prediction = try PredictiveResponseOptimizer.prediction(settings, from: run, in: project)
        applyWorkbook(project.workbook, focus: prediction.worksheetID, action: prediction.title, addedRuns: [prediction])
        selection = .result(prediction.id)
    }

    func savePredictiveSettings(_ settings: [Cell], runID: UUID, onlyIfBetter: Bool = false) throws -> Int? {
        guard !loading, sessionTask == nil, commitEditing(), let project,
              let run = project.runs.first(where: { $0.id == runID }) else {
            throw SigmaError.invalid("Отчёт оптимизации недоступен.")
        }
        let amended = try PredictiveResponseOptimizer.appendingSettings(settings, to: run, in: project, onlyIfBetter: onlyIfBetter)
        if onlyIfBetter, amended == run { return nil }
        guard let index = amended.predictiveOptimization?.solutions.firstIndex(of: settings) else {
            throw SigmaError.invalid("Не удалось сохранить настройки профиля.")
        }
        replaceAnalysisRun(amended, replacing: run, action: "Сохранить настройки профиля")
        return index
    }

    private func replaceAnalysisRun(_ amended: AnalysisRun, replacing previous: AnalysisRun, action: String) {
        guard amended != previous, let index = project?.runs.firstIndex(where: { $0.id == previous.id }),
              project?.runs[index] == previous else { return }
        workbookUndo.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.replaceAnalysisRun(previous, replacing: amended, action: action) }
        }
        workbookUndo.setActionName(action)
        project?.runs[index] = amended
        dirty = true
    }

    func storeRareEventResult(_ run: AnalysisRun, columns: [Column]) throws {
        guard !loading, commitEditing(), var workbook = project?.workbook,
              let id = run.worksheetID, var sheet = workbook.sheets.first(where: { $0.id == id }),
              sheet.dataRevision == run.worksheetRevision else {
            throw SigmaError.invalid("Данные исходного листа изменились. Запустите расчёт ещё раз.")
        }
        var names = Set(sheet.columns.map { $0.name.uppercased() })
        let outputs = columns.map { column in
            var output = column
            var suffix = 1
            while !names.insert(output.name.uppercased()).inserted {
                output.name = "\(column.name)_\(suffix)"
                suffix += 1
            }
            return output
        }
        try sheet.storeAnalysisColumns(outputs)
        try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true)
        applyWorkbook(workbook, focus: id, action: "Записать результаты карты", addedRuns: [run])
        if let last = sheet.columns.last?.id { columnToReveal = (id, last) }
        selection = .result(run.id)
    }

    func addBoxCoxTimeSeries(_ run: AnalysisRun, storage: TimeSeriesBoxCoxFields.Storage) {
        guard storage != .none, let result = run.boxCoxTimeSeries, let output = result.transformed else { addResult(run); return }
        guard !loading, var workbook = project?.workbook else { return }
        do {
            guard let id = run.worksheetID, var sheet = workbook.sheets.first(where: { $0.id == id }),
                  sheet.dataRevision == run.worksheetRevision else {
                throw SigmaError.invalid("Данные исходного листа изменились. Запустите расчёт ещё раз.")
            }
            let previous = sheet
            try sheet.storeNumericColumns([output], replacing: storage.replacement)
            try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true)
            if workbook != project?.workbook {
                applyWorkbook(workbook, focus: id, action: "Записать преобразованный ряд")
                if let column = storage.replacement?.first ?? sheet.columns.last?.id {
                    columnToReveal = (id, column)
                }
            }
            if let updated = workbook.sheets.first(where: { $0.id == id }), result.inputsAreUnchanged(from: previous, to: updated) {
                addResult(result.report(in: updated))
            } else {
                addResult(run)
            }
        } catch { self.error = error.localizedDescription }
    }

    func runSession() {
        let directory = configuredDirectory(preferences.macroDirectory) ?? projectURL?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        runSession(sessionInput, execDirectory: directory)
    }

    // Keep existing alternative IDs available when allocating the next model number.
    nonisolated static func alternativeModels(_ runs: [AnalysisRun], sourceID: UUID) throws -> [AnalysisRun] {
        guard let index = runs.firstIndex(where: { $0.id == sourceID }) else {
            throw SigmaError.invalid("Исходный отчёт больше недоступен. Выберите модель заново.")
        }
        var ordered = runs
        let source = ordered.remove(at: index)
        if let number = source.automaticRegressionObjectID {
            ordered.removeAll { $0.automaticRegressionObjectID == number }
        }
        ordered.insert(source, at: 0)
        return ordered
    }

    func runSession(_ text: String, action: String = "Команды сессии", newSheet: String? = nil,
                    modelIDs: Set<UUID>? = nil, alternativeSourceID: UUID? = nil, execDirectory: URL? = nil) {
        if let sessionTask {
            sessionTask.cancel()
            return
        }
        guard !loading, commitEditing(), let sheet = activeSheet, let snapshot = project else { return }
        let workbook = snapshot.workbook
        let version = projectID
        let brushed = brushedSelections
        sessionIssue = nil
        sessionSummary = nil
        sessionTask = Task {
            defer { if projectID == version { sessionTask = nil } }
            do {
                var input = workbook
                let inputID: Int
                if let base = newSheet {
                    var name = base, suffix = 1
                    while input.sheets.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                        suffix += 1
                        name = base + " " + String(suffix)
                    }
                    inputID = try input.addSheet(name: name, columns: [])
                } else {
                    inputID = sheet.id
                }
                var models = modelIDs.map { ids in snapshot.runs.filter { ids.contains($0.id) } } ?? snapshot.runs
                if let alternativeSourceID {
                    models = try Self.alternativeModels(models, sourceID: alternativeSourceID)
                }
                let result = try await SessionCommands.executeInBackground(text, workbook: input, sheetID: inputID,
                                                                           availableModels: models,
                                                                           precedingHistory: snapshot.sessionHistory,
                                                                           initialRandomState: randomState,
                                                                           execDirectory: execDirectory,
                                                                           workingDirectory: sessionWorkingDirectory,
                                                                           outputFile: sessionOutputFile,
                                                                           brushedSelections: brushed)
                try Task.checkCancellation()
                guard projectID == version, !loading, let current = project?.workbook else { return }
                if newSheet != nil, let issue = result.issue { sessionIssue = issue; return }
                var next = result.workbook
                if current != workbook {
                    guard newSheet == nil, !result.updatesFormulaModeOrAllSheets,
                          current.usesManualFormulas == workbook.usesManualFormulas,
                          current.sheets.first(where: { $0.id == sheet.id }) == sheet else {
                        throw SigmaError.invalid("Данные изменились во время расчёта. Запустите команды повторно.")
                    }
                    next = current
                    if result.worksheet != sheet { try next.replaceSheet(result.worksheet) }
                }
                if next != current {
                    applyWorkbook(next, focus: result.worksheet.id, action: action)
                    if let column = result.lastColumnID { columnToReveal = (result.worksheet.id, column) }
                } else if result.worksheet.id != inputID {
                    columnToReveal = nil
                    activeSheetID = result.worksheet.id
                    selection = .sheet(result.worksheet.id)
                }
                randomState = result.randomState
                if execDirectory != nil {
                    sessionWorkingDirectory = result.workingDirectory
                    sessionOutputFile = result.outputFile
                }
                if !result.history.isEmpty {
                    var usedARIMAIDs = Set(project?.runs.compactMap { $0.automaticARIMA?.objectID } ?? [])
                    var highestARIMAID = max(usedARIMAIDs.max() ?? 0,
                                             result.reports.compactMap { $0.automaticARIMA?.objectID }.max() ?? 0)
                    let reports = result.reports.map { record in
                        var run = record
                        if let id = run.automaticARIMA?.objectID, !usedARIMAIDs.insert(id).inserted {
                            if highestARIMAID < Int.max {
                                highestARIMAID += 1
                                run.automaticARIMA?.objectID = highestARIMAID
                                usedARIMAIDs.insert(highestARIMAID)
                            } else { run.automaticARIMA?.objectID = nil }
                        }
                        return run
                    }
                    if let help = result.history.last(where: { $0.text == "HELP." }) {
                        sessionHelpRequest = help.id
                    }
                    project?.sessionHistory += result.history
                    project?.runs += reports
                    var updatedReportID: UUID?
                    for updated in result.updatedReports {
                        if let index = project?.runs.firstIndex(where: { $0.id == updated.id }) {
                            project?.runs[index] = updated
                            updatedReportID = updated.id
                        }
                    }
                    if let id = reports.last?.id ?? updatedReportID { selection = .result(id) }
                    dirty = true
                    sessionSummary = "Выполнено команд: \(result.history.count)"
                } else if result.issue == nil {
                    sessionSummary = "В редакторе нет команд."
                }
                if let url = sessionOutputFile, execDirectory != nil {
                    sessionSummary = [sessionSummary, "OUTFILE → \(url.lastPathComponent)"].compactMap { $0 }.joined(separator: " · ")
                }
                sessionIssue = result.issue
                var exportIssues: [String] = []
                var exported = 0
                for export in result.graphExports {
                    do {
                        try Task.checkCancellation()
                        switch export.plot {
                        case .anovaGraph(let run, let format, let dpi):
                            exported += try SessionGraphFile.saveANOVA(run, path: export.path, beside: projectURL, format: format, dpi: dpi)
                        case .correlations:
                            try SeriesCorrelationPlot.save(export, beside: projectURL)
                            exported += 1
                        case .dotPlot:
                            exported += try DotPlotView.save(export, beside: projectURL)
                        case .timeSeries:
                            exported += try TimeSeriesPlotView.save(export, beside: projectURL)
                        case .contours(let plots):
                            exported += try ContourPlotView.save(plots, path: export.path, beside: projectURL)
                        case .scatter3D(let plots):
                            exported += try ScatterPlot3DView.save(plots, path: export.path, beside: projectURL)
                        case .attributeCapability:
                            exported += try AttributeCapabilityView.save(export, beside: projectURL)
                        case .nonparametricCapability:
                            try NonparametricCapabilityView.save(export, beside: projectURL)
                            exported += 1
                        case .nonnormalCapability:
                            exported += try NonnormalCapabilityView.save(export, beside: projectURL)
                        case .normalCapability:
                            exported += try NormalCapabilityView.save(export, beside: projectURL)
                        case .automatedCapability:
                            try AutomatedCapabilityView.save(export, beside: projectURL)
                            exported += 1
                        case .fittedLine:
                            exported += try FittedLineView.save(export, beside: projectURL)
                        case .fishbone:
                            try FishboneView.save(export, beside: projectURL)
                            exported += 1
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        exportIssues.append(error.localizedDescription)
                    }
                }
                if exported > 0 {
                    sessionSummary = [sessionSummary, "Графиков сохранено: \(exported)"].compactMap { $0 }.joined(separator: " · ")
                }
                var savedDataFiles = 0
                var exportWarning: String?
                for export in result.worksheetExports {
                    try Task.checkCancellation()
                    do {
                        try export.write()
                        savedDataFiles += 1
                        if let warning = export.compatibilityWarning { exportWarning = warning }
                    } catch {
                        exportIssues.append("Не удалось сохранить «\(export.destination.lastPathComponent)». \(error.localizedDescription)")
                    }
                }
                if savedDataFiles > 0 {
                    sessionSummary = [sessionSummary, "Файлов данных сохранено: \(savedDataFiles)", exportWarning].compactMap { $0 }.joined(separator: " · ")
                }
                if !exportIssues.isEmpty {
                    sessionIssue = ([sessionIssue].compactMap { $0 } + exportIssues).joined(separator: "\n")
                }
            } catch is CancellationError {
                if projectID == version { sessionSummary = "Выполнение отменено." }
            } catch {
                if projectID == version { sessionIssue = error.localizedDescription }
            }
        }
    }

    func undo() { if canUndo { workbookUndo.undo() } }
    func redo() { if canRedo { workbookUndo.redo() } }

    func commitEditing() -> Bool {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return true }
        return window.makeFirstResponder(nil)
    }

    func editSheet(_ id: Int, action: String, _ edit: (inout Worksheet) throws -> Void) {
        changeWorkbook(action, keepSourceResult: true) { workbook in
            guard var sheet = workbook.sheets.first(where: { $0.id == id }) else { return nil }
            try edit(&sheet)
            try workbook.replaceSheet(sheet)
            return id
        }
    }

    func changeWorkbook(_ action: String, keepSourceResult: Bool = false, _ edit: (inout Workbook) throws -> Int?) {
        guard !loading, let previous = project?.workbook else { return }
        do {
            var next = previous
            let focus = try edit(&next)
            guard next != previous else { return }
            applyWorkbook(next, focus: focus, action: action, keepSourceResult: keepSourceResult)
        } catch { self.error = error.localizedDescription }
    }

    func applyWorkbook(_ snapshot: Workbook, focus: Int?, action: String, keepSourceResult: Bool = false,
                               addedRuns: [AnalysisRun] = [], removedRuns: [AnalysisRun] = []) {
        guard let previous = project?.workbook else { return }
        let previousFocus = activeSheetID
        workbookUndo.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.applyWorkbook(previous, focus: previousFocus, action: action, keepSourceResult: keepSourceResult,
                                     addedRuns: removedRuns, removedRuns: addedRuns)
            }
        }
        workbookUndo.setActionName(action)
        if (workbookUndo.isUndoing || workbookUndo.isRedoing), !worksheetLinkStates.isEmpty {
            // A restored range or transfer must not inherit a later activation or file stamp.
            worksheetLinkStates = worksheetLinkStates.filter { address, _ in
                func link(in book: Workbook) -> WorksheetDataLink? {
                    book.sheets.first { $0.id == address.sheetID }?.externalLinks.first { $0.id == address.linkID }
                }
                guard let restored = link(in: snapshot), restored.enabled else { return false }
                return restored == link(in: previous)
            }
        }
        var next = snapshot
        next.preserveSheetIdentifiers(from: previous)
        brushedSelections = brushedSelections.filter { entry in
            next.sheets.contains { $0.id == entry.key && $0.dataRevision == entry.value.revision }
        }
        project?.workbook = next
        if !removedRuns.isEmpty {
            let ids = Set(removedRuns.map(\.id))
            project?.runs.removeAll { ids.contains($0.id) }
        }
        if !addedRuns.isEmpty { project?.runs += addedRuns }
        if let grant = mcpGrant, !next.sheets.contains(where: { $0.id == grant.sheetID }) {
            revokeMCPAccess()
        }
        columnToReveal = nil
        activeSheetID = focus.flatMap { id in next.sheets.first(where: { $0.id == id })?.id } ?? next.sheets.first?.id
        dirty = true
        if keepSourceResult, let activeSheetID, case .result(let id) = selection,
           project?.runs.first(where: { $0.id == id })?.worksheetID == activeSheetID { return }
        selection = activeSheetID.map(Destination.sheet)
    }

    private func load(_ project: SigmaProject, url: URL?, protection: ProjectFileProtection? = nil,
                      digest: SHA256.Digest? = nil) {
        revokeMCPAccess()
        stopWorksheetLinks()
        workbookUndo.removeAllActions()
        sessionTask?.cancel()
        sessionTask = nil
        sessionInput = ""
        sessionSummary = nil
        sessionIssue = nil
        sessionWorkingDirectory = nil
        sessionOutputFile = nil
        lockedProject = nil
        projectID = UUID()
        brushedSelections.removeAll()
        analysisRequest = nil
        worksheetToolbarRequest = nil
        zoomLevels.removeAll()
        self.project = project
        columnToReveal = nil
        projectURL = url
        projectFileDigest = url == nil ? nil : digest
        fileProtection = protection
        activeSheetID = project.workbook.sheets.first?.id
        activeOutputID = nil
        comparedOutputID = nil
        activeOutputOnRight = false
        paneMode = .dataAndOutput
        selection = activeSheetID.map(Destination.sheet)
        dirty = false
    }
}
