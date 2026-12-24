import SigmaCore
import SwiftUI

struct GraphBuilderDialog: View {
    private typealias Kind = GraphBuilder.Kind
    private typealias Field = GraphBuilder.Field

    private struct Job: Hashable {
        let kind: Kind
        let command: String
    }

    private struct Request: Hashable {
        let revision: UUID?
        let jobs: [Job]
    }

    private struct Form: Codable, Equatable {
        var chosenColumns: [String]
        var kind: Kind?
        var filter: GraphBuilder.Filter
        var input: GraphBuilder.Input
        var savedIndex: Int
    }

    @Environment(\.dismiss) private var dismiss
    let workspace: Workspace
    let sheet: Worksheet
    let projectID: UUID
    var tablesOnly = false
    var initialKind: GraphBuilder.Kind? = nil

    @State private var chosenColumns: [String] = []
    @State private var kind: Kind?
    @State private var filter = GraphBuilder.Filter.all
    @State private var input = GraphBuilder.Input()
    @State private var ready: [Job: [AnalysisRun]] = [:]
    @State private var issues: [Job: String] = [:]
    @State private var drawing = false
    @State private var savedIndex = 0
    @State private var lastPreparedJob: Job?
    @State private var editedField: Field?
    @State private var fieldText = ""
    @State private var fieldIssue: String?

    private var rememberedForm: Binding<Form> {
        Binding(get: {
            .init(chosenColumns: chosenColumns, kind: kind, filter: filter, input: input, savedIndex: savedIndex)
        }, set: { form in
            chosenColumns = form.chosenColumns
            kind = form.kind
            filter = form.filter
            input = form.input
            savedIndex = form.savedIndex
        })
    }

    private var binnedOptions: Binding<GraphBuilder.BinnedOptions> {
        Binding(get: { input.binnedOptions ?? .init() }, set: { input.binnedOptions = $0 })
    }

    private var candidates: [Kind: GraphBuilder.Input] {
        let byID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        return GraphBuilder.candidates(columns: chosenColumns.compactMap { byID[$0] })
    }

    private var jobs: [Job] {
        if let kind, let command = input.command(for: kind, in: sheet) { return [.init(kind: kind, command: command)] }
        guard kind == nil else { return [] }
        let proposals = candidates
        return Kind.allCases.compactMap { candidate in
            guard candidate.belongs(to: filter),
                  let command = proposals[candidate]?.command(for: candidate, in: sheet) else { return nil }
            return Job(kind: candidate, command: command)
        }
    }

    private var selectedReports: [AnalysisRun] { jobs.first.flatMap { ready[$0] } ?? [] }
    private var selectedReport: AnalysisRun? {
        selectedReports.indices.contains(savedIndex) ? selectedReports[savedIndex] : selectedReports.first
    }

    var body: some View {
        let request = Request(revision: sheet.dataRevision, jobs: jobs)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tablesOnly ? "Описательная статистика" : initialKind?.rawValue ?? "Конструктор графиков").font(.title2.bold())
                    Text(sheet.name).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if !tablesOnly && initialKind == nil {
                Picker("Тип графика", selection: Binding(get: { kind }, set: { value in chooseKind(value) })) {
                    Text("Галерея").tag(nil as Kind?)
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                .fixedSize()
                }
            }
            .padding(18)
            Divider()
            HSplitView {
                sidebar.frame(minWidth: 180, idealWidth: 195, maxWidth: 240)
                VStack(spacing: 0) {
                    if kind == nil { gallery(request.jobs) }
                    else { detail }
                }
                .frame(minWidth: 505, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                if let fieldIssue { Text(fieldIssue).font(.callout).foregroundStyle(.red) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tablesOnly || kind == .tabulated ? "Создать таблицу" : "Создать график", action: create)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(kind == nil || selectedReport == nil || drawing || workspace.loading || workspace.sessionTask != nil)
            }
            .padding(15)
        }
        .frame(minWidth: 830, idealWidth: 1_030, minHeight: 580, idealHeight: 710)
        .onAppear { if kind == nil { chooseKind(tablesOnly ? .tabulated : initialKind) } }
        .rememberDialog(tablesOnly ? "tabulated-statistics" : initialKind.map { "graph-builder-\($0.rawValue)" } ?? "graph-builder", workspace: workspace, form: rememberedForm, sanitize: sanitize)
        .onChange(of: sheet.dataRevision) { _, _ in
            var form = rememberedForm.wrappedValue
            sanitize(&form, sheet)
            if form != rememberedForm.wrappedValue { rememberedForm.wrappedValue = form }
        }
        .task(id: request) { await prepare(request) }
        .tint(.workspaceAccent)
    }

    private func sanitize(_ form: inout Form, _ sheet: Worksheet) {
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        if let initialKind, form.kind != initialKind {
            form.kind = initialKind
            form.input = GraphBuilder.Input()
        }
        let kind = form.kind
        if kind == .binned, form.input.binnedOptions?.allPairs != true,
           let ys = form.input.columns[.response], let xs = form.input.columns[.x],
           ys.count == xs.count, ys.count > 1 {
            let pairs = zip(ys, xs).filter { y, x in
                columns[y].map { Kind.binned.accepts($0, for: .response) } == true &&
                    columns[x].map { Kind.binned.accepts($0, for: .x) } == true
            }
            form.input.columns[.response] = pairs.map(\.0)
            form.input.columns[.x] = pairs.map(\.1)
        }
        form.chosenColumns = form.chosenColumns.filter { columns[$0] != nil }
        form.input.columns = form.input.columns.mapValues { $0.filter { columns[$0] != nil } }
        for field in form.input.columns.keys {
            form.input.columns[field]?.removeAll { id in
                guard let column = columns[id] else { return true }
                return !(kind?.accepts(column, for: field) ?? true)
            }
        }
        form.input.tableLayers = form.input.tableLayers.filter { columns[$0] != nil }
        form.input.tableSummaries = form.input.tableSummaries?.filter { columns[$0.key]?.kind == .numeric }
        if let id = form.input.tableFrequency, columns[id]?.kind != .numeric { form.input.tableFrequency = nil }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Столбцы").font(.headline)
            if kind != nil {
                Text("Перетащите столбец в поле графика.").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(sheet.columns) { column in
                        if kind == nil {
                            Toggle(isOn: Binding(get: { chosenColumns.contains(column.id) },
                                                 set: { toggle(column.id, on: $0) })) { columnLabel(column) }
                                .toggleStyle(.checkbox)
                                .draggable(column.id)
                        } else {
                            columnLabel(column)
                                .contentShape(Rectangle())
                                .draggable(column.id)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(15)
    }

    private func columnLabel(_ column: Column) -> some View {
        HStack(spacing: 6) {
            Text(column.id).font(.caption.monospaced()).foregroundStyle(.secondary)
            Text(column.name).lineLimit(1)
        }
        .help(column.name)
    }

    private func gallery(_ jobs: [Job]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Категория графика", selection: $filter) {
                ForEach(GraphBuilder.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 470)
            if jobs.isEmpty {
                ContentUnavailableView(chosenColumns.isEmpty ? "Выберите столбцы" : "Нет подходящих графиков",
                                       systemImage: "chart.xyaxis.line",
                                       description: Text(chosenColumns.isEmpty ? "Отметьте столбцы слева, чтобы увидеть варианты." : "Измените набор столбцов или фильтр."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 171), spacing: 12)], spacing: 12) {
                        ForEach(jobs, id: \.kind) { job in
                            galleryTile(job)
                        }
                    }
                }
            }
        }
        .padding(15)
        .dropDestination(for: String.self) { columns, _ in
            guard !columns.isEmpty, columns.allSatisfy({ id in sheet.columns.contains { $0.id == id } }) else {
                fieldIssue = "Перетащите столбцы текущего листа."
                return false
            }
            for column in columns { toggle(column, on: true) }
            fieldIssue = nil
            return true
        }
    }

    private func galleryTile(_ job: Job) -> some View {
        Button { chooseKind(job.kind) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(job.kind.rawValue).font(.subheadline.weight(.medium)).lineLimit(2)
                ZStack {
                    if let report = ready[job]?.first {
                        GraphBuilderPreview(report: report, isThumbnail: true)
                            .frame(width: 544, height: 235)
                            .scaleEffect(0.31)
                            .frame(width: 169, height: 77)
                            .clipped()
                            .accessibilityHidden(true)
                    } else if issues[job] != nil {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 77, maxHeight: 77)
                .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 5))
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.32), in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(job.kind.rawValue)
        .help(issues[job] ?? job.kind.rawValue)
    }

    @ViewBuilder private var detail: some View {
        if let kind {
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(kind.fields, id: \.self) { field in columnField(field, kind: kind) }
                    graphOptions(kind)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: kind.fields.count > 3 ? 230 : 188)
            Divider()
            if let report = selectedReport {
                GraphBuilderPreview(report: report).id(report.id)
                if selectedReports.count > 1 {
                    Picker("Вариант", selection: $savedIndex) {
                        ForEach(selectedReports.indices, id: \.self) { index in
                            Text(kind == .variability || kind == .wafer || kind == .histogram ? selectedReports[index].title
                                 : selectedReports[index].inputs.joined(separator: " · ")).tag(index)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 9)
                }
            } else if let issue = jobs.first.flatMap({ issues[$0] }) {
                ContentUnavailableView("График не построен", systemImage: "exclamationmark.circle", description: Text(issue))
            } else if !jobs.isEmpty {
                ProgressView("Построение графика").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Заполните поля графика", systemImage: "chart.xyaxis.line")
            }
        }
    }

    private func columnField(_ field: Field, kind: Kind) -> some View {
        let ids = input.columns[field, default: []]
        let repeatedAxes = kind == .binned && (field == .x || field == .response)
        let title = kind == .binned && field == .summary ? "Среднее для цвета" : field.rawValue
        return HStack(spacing: 7) {
            Text(title).font(.callout).frame(width: 135, alignment: .leading)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
                        HStack(spacing: 3) {
                            Text(sheet.columns.first(where: { $0.id == id })?.name ?? id).font(.callout)
                            Button {
                                guard input.columns[field] == ids else { return }
                                var updated = input
                                updated.columns[field]?.remove(at: index)
                                let other: Field = field == .x ? .response : .x
                                if repeatedAxes, input.binnedOptions?.allPairs != true,
                                   ids.count > 1, input.columns[other]?.count == ids.count {
                                    updated.columns[other]?.remove(at: index)
                                }
                                input = updated
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(repeatedAxes ? "Убрать \(id), позиция \(index + 1)" : "Убрать \(id)")
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.quaternary, in: .capsule)
                        .draggable(repeatedAxes ? "\(id)|\(field.rawValue)|\(index)" : id)
                        .dropDestination(for: String.self) { items, _ in
                            guard items.count == 1, input.columns[field] == ids,
                                  let reordered = Self.reorderedColumns(ids, dragging: items[0], to: index,
                                                                        repeatedField: repeatedAxes ? field : nil) else { return false }
                            if reordered != ids { input.columns[field] = reordered }
                            return true
                        }
                    }
                    if ids.isEmpty {
                        Text(kind.interval(for: field).lowerBound == 0 ? "Необязательно" : "Выберите столбец")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if editedField == field {
                TextField("Имя или номер", text: $fieldText)
                    .frame(width: 116)
                    .onSubmit { enter(field) }
            }
            Menu {
                Button("Ввести имя или номер…") { editedField = field; fieldText = "" }
                Divider()
                ForEach(sheet.columns.filter { kind.accepts($0, for: field) && (repeatedAxes || !ids.contains($0.id)) }) { column in
                    Button("\(column.id)  \(column.name)") { _ = assign([column.id], to: field) }
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Добавить · \(title)")
            .fixedSize()
        }
        .padding(.vertical, 2)
        .dropDestination(for: String.self) { columns, _ in
            assign(columns, to: field)
        }
    }

    @ViewBuilder private func graphOptions(_ kind: Kind) -> some View {
        if kind.showsStatistic && (kind == .line || input.columns[.summary]?.isEmpty == false) {
            Picker("Показатель", selection: $input.statistic) {
                ForEach(HeatmapAnalysis.Statistic.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .fixedSize()
        }
        if kind.showsOverlay, (input.columns[.measurements]?.count ?? 0) > 1 {
            Toggle("Наложить ряды", isOn: $input.overlay)
        }
        switch kind {
        case .probability:
            Picker("Распределение", selection: $input.distribution) {
                ForEach(GroupedProbabilityPlot.Distribution.allCases, id: \.self) { Text($0.title).tag($0) }
            }.fixedSize()
        case .scatter:
            Toggle("Линия регрессии", isOn: $input.fittedLine)
            DisclosureGroup("Символы точек") {
                LabeledContent("Формы символов (коды)") {
                    TextField("Формы символов (коды)", text: Binding(get: { input.symbolTypes ?? "" }, set: { input.symbolTypes = $0.isEmpty ? nil : $0 }), prompt: Text("Например, 2 3 или C5"))
                }
                LabeledContent("Цвета символов (коды)") {
                    TextField("Цвета символов (коды)", text: Binding(get: { input.symbolColors ?? "" }, set: { input.symbolColors = $0.isEmpty ? nil : $0 }), prompt: Text("Например, 25 74 или C6"))
                }
                LabeledContent("Размеры символов") {
                    TextField("Размеры символов", text: Binding(get: { input.symbolSizes ?? "" }, set: { input.symbolSizes = $0.isEmpty ? nil : $0 }), prompt: Text("Например, 1 2 или C7"))
                }
                Text("Одно значение применяется ко всем точкам; несколько — к строкам или группам по порядку.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .binned:
            Picker("Сопоставление осей", selection: binnedOptions.allPairs) {
                Text("Пары по порядку").tag(false)
                Text("Все сочетания X и Y").tag(true)
            }
            if input.columns[.group, default: []].count > 1 {
                Toggle("Группировать по каждому столбцу отдельно", isOn: binnedOptions.independent)
            }
            Toggle("Общая ось X", isOn: binnedOptions.sameX)
            Toggle("Общая ось Y", isOn: binnedOptions.sameY)
            Toggle("Общая цветовая шкала", isOn: binnedOptions.sameGradient)
            Toggle("Логарифмическая ось X", isOn: binnedOptions.logX)
            Toggle("Логарифмическая ось Y", isOn: binnedOptions.logY)
            Picker("Цветовая шкала", selection: binnedOptions.gradient) {
                ForEach(GraphColorGradient.allCases, id: \.self) { gradient in
                    Text(gradient.label).tag(gradient.rawValue)
                }
            }
            if binnedOptions.wrappedValue.gradient == GraphColorGradient.diverging.rawValue {
                TextField("Центр шкалы", text: binnedOptions.center, prompt: Text("Автоматически"))
            }
        case .tabulated:
            ForEach(input.columns[.summary, default: []], id: \.self) { id in
                if let column = sheet.columns.first(where: { $0.id == id }) {
                    TabulatedSummaryFields(columnName: column.name, options: Binding(
                        get: { input.tableSummary(for: id) },
                        set: { options in
                            var summaries = input.tableSummaries ?? [:]
                            summaries[id] = options
                            input.tableSummaries = summaries
                        }
                    ))
                }
            }
            if tablesOnly {
                DisclosureGroup("Слои таблицы") {
                    ForEach(sheet.columns) { column in
                        Toggle(column.name, isOn: Binding(get: { input.tableLayers.contains(column.id) }, set: { enabled in
                            if enabled { input.tableLayers.append(column.id) }
                            else { input.tableLayers.removeAll { $0 == column.id } }
                        }))
                        .disabled(input.columns[.category, default: []].contains(column.id)
                                  || input.columns[.secondCategory, default: []].contains(column.id))
                    }
                }
                Picker("Столбец частот", selection: $input.tableFrequency) {
                    Text("Каждая строка — одно наблюдение").tag(nil as String?)
                    ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                        Text(column.name).tag(Optional(column.id))
                    }
                }
            }
            Toggle("Частота", isOn: $input.tableCounts)
            Toggle("Процент от строки", isOn: $input.tableRowPercent)
            Toggle("Процент от столбца", isOn: $input.tableColumnPercent)
            Toggle("Процент от общего итога", isOn: $input.tableTotalPercent)
            Toggle("Показывать пропущенные категории", isOn: $input.tableDisplayMissing)
            if input.tableDisplayMissing {
                Toggle("Включать пропуски в итоги", isOn: $input.tableCountMissing)
            }
            Toggle("Показывать итоги", isOn: $input.tableMargins)
        case .wafer:
            WaferPlotFields(options: $input.wafer, grouped: input.columns[.group]?.isEmpty == false)
        case .variability:
            VariabilityChartSettingsFields(settings: $input.variability,
                                           factorNames: input.columns[.factors, default: []].compactMap { id in
                sheet.columns.first(where: { $0.id == id })?.name
            }, groupCount: input.columns[.group, default: []].count, fromBuilder: true)
        case .pie: Toggle("Кольцевая диаграмма", isOn: $input.ring)
        case .pareto: Toggle("Накопительный процент", isOn: $input.cumulative)
        case .interval:
            VStack(alignment: .leading) {
                HStack {
                    Text("Уровень доверия, %")
                    TextField("Уровень доверия", value: $input.confidence, format: .number)
                        .labelsHidden().frame(width: 90)
                }
                if !GraphBuilder.Input.confidenceRange.contains(input.confidence) {
                    Text("Укажите уровень доверия от 1 до 99,99 %.").font(.callout).foregroundStyle(.red)
                }
            }
        default: EmptyView()
        }
    }

    private func chooseKind(_ newKind: Kind?) {
        guard kind != newKind else { return }
        kind = newKind
        input = newKind.flatMap { candidates[$0] } ?? GraphBuilder.Input()
        savedIndex = 0
        editedField = nil
        fieldIssue = nil
    }

    private func toggle(_ id: String, on: Bool) {
        if on {
            if !chosenColumns.contains(id) { chosenColumns.append(id) }
        } else {
            chosenColumns.removeAll { $0 == id }
        }
    }

    nonisolated static func reorderedColumns(_ ids: [String], dragging token: String, to index: Int,
                                             repeatedField: GraphBuilder.Field?) -> [String]? {
        guard ids.indices.contains(index) else { return nil }
        let source: Int
        if let field = repeatedField {
            let parts = token.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[1] == field.rawValue,
                  let position = Int(parts[2]), ids.indices.contains(position),
                  ids[position] == parts[0] else { return nil }
            source = position
        } else {
            guard let position = ids.firstIndex(of: token) else { return nil }
            source = position
        }
        var reordered = ids
        let column = reordered.remove(at: source)
        reordered.insert(column, at: index)
        return reordered
    }

    nonisolated static func columnID(_ input: String, in sheet: Worksheet) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SigmaError.invalid("Введите имя или номер столбца.") }
        let digits = text.dropFirst()
        if text.uppercased().first == "C", !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard let number = Int(digits), let column = sheet.columns.first(where: { $0.id == "C\(number)" }) else {
                throw SigmaError.invalid("Столбец с таким номером не найден.")
            }
            return column.id
        }
        let matches = sheet.columns.filter { $0.name.caseInsensitiveCompare(text) == .orderedSame }
        guard let column = matches.first else { throw SigmaError.invalid("Столбец не найден.") }
        guard matches.count == 1 else {
            throw SigmaError.invalid("На листе несколько столбцов «\(text)». Укажите номер, например \(column.id).")
        }
        return column.id
    }

    private func enter(_ field: Field) {
        do {
            if assign([try Self.columnID(fieldText, in: sheet)], to: field) { editedField = nil }
        } catch { fieldIssue = error.localizedDescription }
    }

    private func assign(_ columns: [String], to field: Field) -> Bool {
        guard let kind else { return false }
        do {
            input = try Self.assigning(columns, to: field, kind: kind, input: input, sheet: sheet)
            fieldIssue = nil
            return true
        } catch {
            fieldIssue = error.localizedDescription
            return false
        }
    }

    nonisolated static func assigning(_ columns: [String], to field: GraphBuilder.Field, kind: GraphBuilder.Kind,
                                     input: GraphBuilder.Input, sheet: Worksheet) throws -> GraphBuilder.Input {
        let maximum = kind.interval(for: field).upperBound
        guard !columns.isEmpty, kind.fields.contains(field) else {
            throw SigmaError.invalid("Выберите столбец и поле графика.")
        }
        guard maximum != 1 || columns.count == 1 else { throw SigmaError.invalid("Перетащите один столбец.") }
        var updated = input
        for token in columns {
            let id: String
            if token.contains("|") {
                let parts = token.split(separator: "|", omittingEmptySubsequences: false)
                guard kind == .binned, parts.count == 3,
                      let source = GraphBuilder.Field(rawValue: String(parts[1])),
                      source == .x || source == .response,
                      let position = Int(parts[2]), String(position) == parts[2],
                      let ids = input.columns[source], ids.indices.contains(position),
                      ids[position] == parts[0] else {
                    throw SigmaError.invalid("Положение столбца изменилось. Перетащите его ещё раз.")
                }
                id = String(parts[0])
            } else {
                id = token
            }
            guard let selected = sheet.columns.first(where: { $0.id == id }), kind.accepts(selected, for: field) else {
                throw SigmaError.invalid("Тип столбца не подходит для поля «\(field.rawValue)».")
            }
            let ids = updated.columns[field, default: []]
            if ids.contains(id) && !(kind == .binned && (field == .x || field == .response)) { continue }
            if maximum == 1 {
                updated.columns[field] = [id]
            } else {
                guard ids.count < maximum else { throw SigmaError.invalid("Допустимо столбцов: \(maximum).") }
                updated.columns[field] = ids + [id]
            }
            if field == .category || field == .secondCategory { updated.tableLayers.removeAll { $0 == id } }
            if kind != .binned {
                for role in kind.fields where role != field { updated.columns[role]?.removeAll { $0 == id } }
            }
        }
        return updated
    }

    private func prepare(_ request: Request) async {
        ready = [:]
        issues = [:]
        drawing = !request.jobs.isEmpty
        if let job = request.jobs.first {
            if let previous = lastPreparedJob, previous != job { savedIndex = 0 }
            lastPreparedJob = job
        }
        let book = Workbook(name: sheet.name, sheets: [sheet])
        for job in request.jobs {
            do {
                try Task.checkCancellation()
                let output = try await SessionCommands.executeInBackground(job.command, workbook: book, sheetID: sheet.id)
                try Task.checkCancellation()
                if let issue = output.issue { issues[job] = issue }
                else {
                    if job == request.jobs.first, !output.reports.indices.contains(savedIndex) { savedIndex = 0 }
                    ready[job] = output.reports
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                issues[job] = error.localizedDescription
            }
        }
        drawing = false
    }

    private func create() {
        guard let report = selectedReport, workspace.projectID == projectID,
              !workspace.loading, workspace.sessionTask == nil, workspace.commitEditing(),
              workspace.activeSheet?.id == sheet.id, workspace.activeSheet?.dataRevision == report.worksheetRevision else {
            fieldIssue = "Исходный лист изменился. Дождитесь обновления графика."
            return
        }
        Self.saveResults(selectedReports, selected: report, kind: kind, workspace: workspace)
        dismiss()
    }

    @MainActor static func saveResults(_ reports: [AnalysisRun], selected: AnalysisRun,
                                       kind: GraphBuilder.Kind?, workspace: Workspace) {
        if kind == .variability || kind == .wafer || kind == .binned || kind == .histogram {
            for result in reports { workspace.addResult(result) }
            workspace.selection = .result(selected.id)
        } else {
            workspace.addResult(selected)
        }
    }
}

private struct TabulatedSummaryFields: View {
    let columnName: String
    @Binding var options: GraphBuilder.TableSummary

    var body: some View {
        DisclosureGroup("Показатели · \(columnName)") {
            ForEach(GraphBuilder.TableSummary.available, id: \.self) { statistic in
                Toggle(GraphBuilder.TableSummary.label(for: statistic), isOn: Binding(
                    get: { options.statistics.contains(statistic) },
                    set: { enabled in
                        if enabled { options.statistics.insert(statistic) }
                        else { options.statistics.remove(statistic) }
                    }
                ))
                switch statistic {
                case .percentile where options.statistics.contains(.percentile):
                    TextField("Уровень процентиля, %", text: $options.percentile, prompt: Text("0–100"))
                case .between where options.statistics.contains(.between):
                    TextField("Первое значение", text: $options.first)
                    TextField("Второе значение", text: $options.second)
                case .equal where options.statistics.contains(.equal):
                    TextField("Заданные значения", text: $options.equalValues, prompt: Text("Через пробел"))
                default:
                    EmptyView()
                }
            }
        }
    }
}
