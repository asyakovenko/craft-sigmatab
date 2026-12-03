import SigmaCore
import SwiftUI

struct ReliabilityDataDialog: View {
    private typealias Definition = ReliabilityDataDefinition
    private typealias Fit = ReliabilityDistributionID

    enum Method: String, CaseIterable {
        case parametric = "С распределением"
        case survival = "Кривая выживаемости"
        case actuarial = "Таблица дожития"
    }

    @Bindable var workspace: Workspace
    let procedure: ReliabilityDataDefinition.Procedure
    @Environment(\.dismiss) private var dismiss
    @State private var definition = Definition()
    @State private var chosen: UUID?
    @State private var definitionName = ""
    @State private var removeDefinition = false
    @State private var issue: String?
    @State private var task: Task<Void, Never>?
    @State private var settings = ReliabilityDistributionIDFields.Form()
    @State private var distribution = Fit.Model.weibull
    @State private var method = Method.parametric
    @State private var intervalEnd = ""
    @State private var intervalStep = ""
    @State private var timePoints = ""
    @State private var failureProbability = false
    @State private var showCensored = false
    @State private var excludedCauses: Set<Cell> = []
    @State private var competingEndpoint = ReliabilityLifeTest.CompetingEndpoint.midpoint
    @State private var showComponents = true
    @State private var causeDistributions: [Cell: Fit.Model] = [:]
    @State private var showHazard = false
    @State private var additionalTimes = false

    private var isLifeTest: Bool { procedure == .parametric || procedure == .nonparametric }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Form {
                    savedDefinitions(for: sheet)
                    dataFields(for: sheet)
                    analysisFields(for: sheet)
                }.formStyle(.grouped)
                if let issue { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button(task == nil ? "Закрыть" : "Отменить расчёт", role: .cancel) {
                        if let task { task.cancel() } else { dismiss() }
                    }
                    Button("Выполнить") { run(in: sheet) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(task != nil || workspace.loading || workspace.sessionTask != nil)
                }
            } else {
                Text("Откройте лист с данными о времени до отказа.")
                Button("Закрыть") { dismiss() }
            }
        }
        .padding(16)
        .frame(width: 610, height: 690)
        .onDisappear { task?.cancel() }
    }

    private func savedDefinitions(for sheet: Worksheet) -> some View {
        Section("Определение данных") {
            Picker("Источник", selection: $chosen) {
                Text("Пользовательское").tag(UUID?.none)
                ForEach(sheet.reliabilityDefinitions) { item in
                    Text(item.name).tag(Optional(item.id))
                }
            }
            .onChange(of: chosen) { _, id in
                guard let item = sheet.reliabilityDefinitions.first(where: { $0.id == id }) else {
                    definitionName = ""
                    return
                }
                definition = item.definition
                definitionName = item.name
                do { try item.validate(in: sheet); issue = nil }
                catch { issue = "Сохранённое определение требует проверки. " + error.localizedDescription }
            }
            TextField("Имя", text: $definitionName)
            HStack {
                Button("Сохранить") { save(in: sheet) }
                    .disabled(definitionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || task != nil)
                if let id = chosen {
                    Button("Переименовать") {
                        edit("Переименовать определение данных", sheet: sheet) {
                            try $0.renameReliabilityDefinition(id, to: definitionName)
                        }
                    }.disabled(task != nil)
                    Button("Удалить…", role: .destructive) { removeDefinition = true }.disabled(task != nil)
                }
            }
        }
        .confirmationDialog("Удалить сохранённое определение?", isPresented: $removeDefinition, titleVisibility: .visible) {
            Button("Удалить определение", role: .destructive) {
                if let id = chosen, edit("Удалить определение данных", sheet: sheet, {
                    try $0.deleteReliabilityDefinition(id)
                }) { chosen = nil }
            }
        }
    }

    @ViewBuilder private func dataFields(for sheet: Worksheet) -> some View {
        let numeric = sheet.visibleColumns.filter { $0.kind == .numeric }
        let categorical = sheet.visibleColumns.filter { $0.kind != .dateSerial }
        Section("Исходные данные") {
            Picker("Цензурирование", selection: $definition.censoring) {
                ForEach(Definition.Censoring.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Размещение данных", selection: $definition.layout) {
                if definition.censoring == .warranty {
                    Text("Отгрузки в столбце").tag(Definition.Layout.unstacked)
                    Text("Отгрузки в первой строке").tag(Definition.Layout.stacked)
                } else {
                    Text("Отдельные столбцы для выборок").tag(Definition.Layout.unstacked)
                    Text("Общие столбцы и идентификатор выборки").tag(Definition.Layout.stacked)
                }
            }
            .onChange(of: definition.layout) { _, layout in
                if layout == .stacked, definition.rows.count > 1 { definition.rows = Array(definition.rows.prefix(1)) }
            }

            if definition.censoring == .warranty {
                if definition.layout == .unstacked { column("Отгрузки", $definition.sales, numeric) }
                DisclosureGroup("Возвраты · \(definition.returns.count)") {
                    ForEach(numeric) { source in
                        Toggle(source.name, isOn: Binding(get: { definition.returns.contains(source.id) }, set: { value in
                            if value { definition.returns.append(source.id) }
                            else { definition.returns.removeAll { $0 == source.id } }
                        }))
                    }
                }
                if !definition.returns.isEmpty {
                    Text(definition.returns.compactMap { id in numeric.first { $0.id == id }?.name }.joined(separator: " → "))
                        .font(.caption)
                }
            } else if definition.layout == .stacked {
                column("Идентификатор выборки", $definition.group, categorical)
            }
        }
        if definition.censoring != .warranty {
            ForEach(definition.rows.indices, id: \.self) { index in
                Section("Выборка \(index + 1)") {
                    sampleFields(index, numeric: numeric, categorical: categorical)
                    if definition.rows.count > 1 {
                        Button("Убрать выборку", role: .destructive) { definition.rows.remove(at: index) }
                    }
                }
            }
            if definition.layout == .unstacked, definition.rows.count < 50 {
                Button("Добавить выборку") { definition.rows.append(.init()) }
            }
        }
    }

    @ViewBuilder private func sampleFields(_ index: Int, numeric: [Column], categorical: [Column]) -> some View {
        let row = $definition.rows[index]
        column(definition.censoring == .interval ? "Начало интервала" : "Время до отказа", row.sample, numeric)
        switch definition.censoring {
        case .rightCensored:
            column("Столбец состояния", Binding(get: { definition.rows[index].censoring }, set: { id in
                definition.rows[index].censoring = id
                definition.rows[index].censorValue = nil
            }), categorical)
            if let values = categorical.first(where: { $0.id == definition.rows[index].censoring })?.values {
                let levels = Set(values.filter { $0 != .missing }).sorted { $0.editingText < $1.editingText }
                if levels.count <= 2 {
                    Picker("Значение для цензурирования", selection: row.censorValue) {
                        Text("По данным").tag(Cell?.none)
                        ForEach(levels, id: \.self) { Text($0.editingText).tag(Optional($0)) }
                    }
                }
            }
        case .rightTime, .rightFailure:
            TextField(definition.censoring == .rightTime ? "Время цензурирования" : "Число отказов", value: row.cutoff,
                      format: .number)
        case .interval:
            column("Конец интервала", row.end, numeric)
        case .uncensored, .warranty: EmptyView()
        }
        column("Частота", row.frequency, numeric, optional: true)
        if isLifeTest {
            column("Причина отказа", row.failureMode, categorical, optional: true)
        }
    }

    private func column(_ label: String, _ selection: Binding<String?>, _ columns: [Column], optional: Bool = false) -> some View {
        Picker(label, selection: selection) {
            Text(optional ? "Нет" : "Выберите столбец").tag(String?.none)
            ForEach(columns) { value in Text(value.id + " · " + value.name).tag(Optional(value.id)) }
        }
    }

    @ViewBuilder private func analysisFields(for sheet: Worksheet) -> some View {
        Section("Расчёт") {
            if procedure == .identification {
                ReliabilityDistributionIDFields(sheet: sheet, form: $settings, intervalPositions: definition.censoring.usesIntervals).modelFields
            } else {
                if procedure == .overview || procedure == .nonparametric {
                    Picker("Метод", selection: $method) {
                        ForEach(Method.allCases.filter { procedure == .overview || $0 != .parametric }, id: \.self) {
                            Text($0 == .survival ? (definition.censoring.usesIntervals ? "Тёрнбулл" : "Каплан — Мейер") : $0.rawValue).tag($0)
                        }
                    }
                }
                if procedure == .parametric || (procedure == .overview && method == .parametric) {
                    Picker("Распределение", selection: $distribution) {
                        ForEach(Fit.models) { Text($0.name).tag($0) }
                    }
                    Picker("Метод оценки", selection: $settings.options.method) {
                        ForEach(Fit.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                if method == .actuarial && !definition.censoring.usesIntervals {
                    TextField("Верхняя граница интервалов", text: $intervalEnd)
                    TextField("Шаг интервалов", text: $intervalStep)
                }
                if isLifeTest {
                    failureModeOptions(for: sheet)
                    if procedure == .parametric {
                        Toggle("График интенсивности отказов", isOn: $showHazard)
                    } else if method == .actuarial && definition.censoring.usesIntervals {
                        Toggle("Медиана остаточного ресурса", isOn: $additionalTimes)
                    }
                    TextField("Времена для оценок", text: $timePoints)
                    TextField("Процентили, %", text: $settings.percentiles)
                    Toggle("Накопленная вероятность отказа", isOn: $failureProbability)
                }
                TextField("Доверие, %", text: $settings.confidence, prompt: Text("95"))
                Picker("Доверительный интервал", selection: $settings.options.confidenceSide) {
                    ForEach(Fit.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if !definition.censoring.usesIntervals {
                    Toggle("Показать цензурированные наблюдения", isOn: $showCensored)
                }
            }
        }
        .onAppear { if procedure == .nonparametric && method == .parametric { method = .survival } }
    }

    private func failureModeLabels(in sheet: Worksheet) -> Set<Cell> {
        guard definition.censoring != .warranty else { return [] }
        let columns = Set(definition.rows.compactMap(\.failureMode))
        return Set(sheet.columns.filter { columns.contains($0.id) }.flatMap(\.values).filter {
            $0 != .missing && !$0.editingText.trimmingCharacters(in: .whitespaces).isEmpty
        })
    }

    @ViewBuilder private func failureModeOptions(for sheet: Worksheet) -> some View {
        let labels = failureModeLabels(in: sheet).sorted { $0.editingText < $1.editingText }
        if !labels.isEmpty, definition.censoring != .warranty {
            DisclosureGroup("Причины отказа") {
                Toggle("Показывать отдельные результаты", isOn: $showComponents)
                if definition.censoring == .interval {
                    Picker("Момент цензурирования прочих причин", selection: $competingEndpoint) {
                        ForEach(ReliabilityLifeTest.CompetingEndpoint.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                ForEach(labels.prefix(50), id: \.self) { label in
                    Toggle(label.editingText, isOn: Binding(get: { !excludedCauses.contains(label) }, set: { value in
                        if value { excludedCauses.remove(label) } else { excludedCauses.insert(label) }
                    }))
                    if procedure == .parametric && !excludedCauses.contains(label) {
                        Picker("Распределение · " + label.editingText,
                               selection: Binding(get: { causeDistributions[label] }, set: { causeDistributions[label] = $0 })) {
                            Text("По умолчанию").tag(Fit.Model?.none)
                            ForEach(Fit.models) { Text($0.name).tag(Optional($0)) }
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    private func edit(_ action: String, sheet: Worksheet, _ change: (inout Worksheet) throws -> Void) -> Bool {
        guard workspace.commitEditing() else { return false }
        workspace.error = nil
        workspace.editSheet(sheet.id, action: action, change)
        issue = workspace.error
        return issue == nil
    }

    private func save(in sheet: Worksheet) {
        var id: UUID?
        if edit("Сохранить определение данных", sheet: sheet, { source in
            id = try source.saveReliabilityDefinition(definition, named: definitionName, replacing: chosen)
        }) { chosen = id }
    }

    private func run(in source: Worksheet) {
        guard workspace.commitEditing(), let sheet = workspace.activeSheet, sheet.id == source.id else { return }
        do {
            var options = Definition.Options()
            options.fit = try settings.configuredOptions()
            options.distribution = distribution
            options.times = try timePoints.split(whereSeparator: { $0.isWhitespace }).map { token in
                guard let time = try settings.number(String(token)) else {
                    throw SigmaError.invalid("Введите времена для оценок через пробел.")
                }
                return time
            }
            options.failureProbability = failureProbability
            options.showCensored = showCensored
            options.failureModes.endpoint = competingEndpoint
            let labels = failureModeLabels(in: sheet)
            options.failureModes.eliminate = excludedCauses.intersection(labels)
            options.failureModes.showComponents = showComponents
            options.failureModes.distributions = causeDistributions.filter { labels.contains($0.key) }
            if procedure == .parametric && showHazard {
                options.plots = [.probability, failureProbability ? .failure : .survival, .hazard]
            }
            if procedure == .nonparametric, method == .actuarial, definition.censoring.usesIntervals, additionalTimes {
                options.tables = [.method, .censoring, .characteristics, .probability, .actuarial, .hazard, .additionalTimes]
            }
            if let item = sheet.reliabilityDefinitions.first(where: { $0.id == chosen && $0.definition == definition }) {
                try item.validate(in: sheet)
            }
            if procedure == .overview || procedure == .nonparametric {
                switch method {
                case .parametric: break
                case .survival: options.nonparametricMode = definition.censoring.usesIntervals ? .turnbull : .kaplanMeier
                case .actuarial:
                    if definition.censoring.usesIntervals { options.nonparametricMode = .intervalActuarial }
                    else {
                        guard let end = try settings.number(intervalEnd), let step = try settings.number(intervalStep) else {
                            throw SigmaError.invalid("Введите верхнюю границу и шаг интервалов.")
                        }
                        options.nonparametricMode = .actuarial(.regular(end: end, step: step))
                    }
                }
            }
            let specification = definition, procedure = procedure, parameters = options, project = workspace.projectID
            issue = nil
            task = Task {
                defer { task = nil }
                let worker = Task.detached {
                    try specification.run(procedure, in: sheet, options: parameters, cancellation: Task.checkCancellation)
                }
                do {
                    let report = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: { worker.cancel() }
                    try Task.checkCancellation()
                    guard workspace.projectID == project, workspace.activeSheet == sheet else {
                        throw SigmaError.invalid("Лист изменился во время расчёта. Выполните анализ повторно.")
                    }
                    if !sheet.reliabilityDefinitions.contains(where: { $0.definition == specification }) {
                        let names = Set(sheet.reliabilityDefinitions.map(\.name))
                        let timestamp = Date.now.formatted(date: .numeric, time: .standard)
                        let base = "Определение (" + timestamp + ")"
                        var name = base
                        var suffix = 2
                        while names.contains(name) {
                            name = base + " · " + String(suffix)
                            suffix += 1
                        }
                        guard edit("Сохранить определение данных", sheet: sheet, { source in
                            try source.saveReliabilityDefinition(specification, named: name)
                        }) else { return }
                    }
                    workspace.addResult(report)
                    dismiss()
                } catch is CancellationError {
                    issue = nil
                } catch { issue = error.localizedDescription }
            }
        } catch { issue = error.localizedDescription }
    }
}
