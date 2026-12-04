import SigmaCore
import SwiftUI

struct AssistantCapabilityWindow: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: Workspace
    let comparison: Bool

    init(workspace: Workspace, comparison: Bool = false) {
        self.workspace = workspace
        self.comparison = comparison
    }

    private enum Mode: String, CaseIterable, Identifiable {
        case complete = "Полный анализ"
        case snapshot = "Экспресс-анализ"
        case binomial = "% дефектных изделий"
        case poisson = "Дефекты на единицу"

        var id: Self { self }
        var measuresDefects: Bool { self == .binomial || self == .poisson }
    }

    private enum Grouping: String, CaseIterable, Identifiable {
        case size = "Постоянный размер"
        case identifier = "Столбец подгрупп"
        case rows = "Подгруппы по строкам"

        var id: Self { self }
    }

    private struct Phase {
        var grouping = Grouping.size
        var response: String?
        var subgroup: String?
        var chosenColumns = Set<String>()
        var size = "1"
        var laney = false
        var boxCox = false
    }

    @State private var mode = Mode.complete
    @State private var before = Phase()
    @State private var after = Phase()
    @State private var lower = ""
    @State private var upper = ""
    @State private var target = ""
    @State private var maximum = ""
    @State private var combine = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private func usesMultiple(_ phase: Phase) -> Bool {
        mode == .snapshot ? combine : mode == .complete && phase.grouping == .rows
    }
    private func hasInput(_ phase: Phase) -> Bool {
        usesMultiple(phase) ? !phase.chosenColumns.isEmpty : phase.response != nil
    }
    private var canRun: Bool {
        !workspace.loading && workspace.sessionTask == nil && task == nil && workspace.activeSheet != nil
            && hasInput(before) && (!comparison || hasInput(after))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Сценарий", selection: $mode) {
                ForEach(Mode.allCases.filter { !comparison || $0 != .snapshot }) { Text($0.rawValue).tag($0) }
            }
            .disabled(task != nil)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if comparison {
                        HStack(alignment: .top, spacing: 20) {
                            GroupBox("До") { phaseFields($before, stage: "До") }
                            GroupBox("После") { phaseFields($after, stage: "После") }
                        }
                    } else {
                        phaseFields($before)
                    }
                    Divider()
                    if mode.measuresDefects {
                        numberField(mode == .binomial ? "Допустимый % дефектных изделий" : "Допустимые дефекты на единицу",
                                    text: $maximum)
                    } else {
                        numberField("Нижняя граница допуска", text: $lower)
                        numberField("Верхняя граница допуска", text: $upper)
                        numberField("Цель для среднего (необязательно)", text: $target)
                    }
                }
                .disabled(task != nil)
            }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if task != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: run).keyboardShortcut(.defaultAction).disabled(!canRun)
            }
        }
        .padding(20)
        .frame(width: comparison ? 800 : 530, height: comparison ? 395 : 405)
        .onDisappear { task?.cancel() }
        .onAppear(perform: resetColumns)
        .onChange(of: workspace.activeSheetID) { resetColumns() }
        .onChange(of: workspace.projectID) { resetColumns() }
        .onChange(of: mode) { resetColumns() }
    }

    private func phaseFields(_ phase: Binding<Phase>, stage: String? = nil) -> some View {
        let selected = phase.wrappedValue
        func accessLabel(_ field: String) -> String {
            stage.map { "\($0) · \(field)" } ?? field
        }
        return VStack(alignment: .leading, spacing: 10) {
            if mode == .snapshot {
                Toggle("Объединить несколько столбцов в одну выборку", isOn: $combine)
            } else {
                Picker("Подгруппы", selection: phase.grouping) {
                    ForEach(Grouping.allCases.filter { !mode.measuresDefects || $0 != .rows }) { grouping in
                        Text(mode.measuresDefects && grouping == .identifier ? "Столбец размеров" : grouping.rawValue)
                            .tag(grouping)
                    }
                }
                .accessibilityLabel(accessLabel("Подгруппы"))
            }
            if usesMultiple(selected) {
                ForEach(numeric) { column in
                    Toggle(columnLabel(column), isOn: Binding(
                        get: { phase.wrappedValue.chosenColumns.contains(column.id) },
                        set: { value in
                            if value { phase.wrappedValue.chosenColumns.insert(column.id) }
                            else { phase.wrappedValue.chosenColumns.remove(column.id) }
                        }
                    ))
                    .accessibilityLabel(accessLabel(columnLabel(column)))
                }
            } else {
                let label = mode.measuresDefects ? "Число дефектов" : "Измерения"
                columnPicker(label, selection: phase.response, candidates: numeric)
                    .accessibilityLabel(accessLabel(label))
            }
            if mode != .snapshot && selected.grouping == .size {
                numberField("Размер подгруппы", text: phase.size, accessibility: accessLabel("Размер подгруппы"))
            }
            if mode != .snapshot && selected.grouping == .identifier {
                let label = mode.measuresDefects ? "Размеры подгрупп" : "Идентификаторы подгрупп"
                columnPicker(label, selection: phase.subgroup,
                             candidates: (mode.measuresDefects ? numeric : columns).filter { $0.id != selected.response })
                    .accessibilityLabel(accessLabel(label))
            }
            if mode.measuresDefects {
                Toggle("Использовать карту Лейни", isOn: phase.laney)
                    .accessibilityLabel(accessLabel("Использовать карту Лейни"))
            } else {
                Toggle("Применить Бокса — Кокса при подтверждённой нормальности", isOn: phase.boxCox)
                    .accessibilityLabel(accessLabel("Бокс — Кокс"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func columnLabel(_ column: Column) -> String { "\(column.id) · \(column.name)" }

    private func columnPicker(_ label: String, selection: Binding<String?>, candidates: [Column]) -> some View {
        Picker(label, selection: selection) {
            Text("Выберите столбец").tag(nil as String?)
            ForEach(candidates) { Text(columnLabel($0)).tag(Optional($0.id)) }
        }
    }

    private func numberField(_ label: String, text: Binding<String>, accessibility: String? = nil) -> some View {
        LabeledContent(label) {
            TextField("", text: text)
                .accessibilityLabel(accessibility ?? label)
                .frame(width: 112)
        }
    }

    private func resetColumns() {
        error = nil
        if comparison {
            before = Phase(response: numeric.first?.id, size: mode.measuresDefects ? "100" : "1")
            after = Phase(response: numeric.dropFirst().first?.id, size: before.size)
            before.chosenColumns = Set(before.response.map { [$0] } ?? [])
            after.chosenColumns = Set(after.response.map { [$0] } ?? [])
        } else if mode.measuresDefects {
            let names = ["Unanswered Calls", "Defects", "Defective", "Дефекты"]
            before.response = numeric.first(where: { candidate in
                names.contains { candidate.name.caseInsensitiveCompare($0) == .orderedSame }
            })?.id ?? numeric.first?.id
            before.subgroup = numeric.first { $0.id != before.response }?.id
            before.grouping = before.subgroup == nil ? .size : .identifier
        } else {
            before.response = numeric.first?.id
            before.subgroup = nil
            before.grouping = .size
            before.chosenColumns = Set(before.response.map { [$0] } ?? [])
        }
    }

    private func run() {
        error = nil
        guard workspace.commitEditing(), let sheet = workspace.activeSheet else { return }
        do {
            let input = try analysis(in: sheet)
            let project = workspace.projectID
            task = Task {
                let worker = Task.detached(priority: .userInitiated, operation: input)
                defer { task = nil }
                do {
                    let run = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                    guard workspace.projectID == project,
                          workspace.project?.workbook.sheets.first(where: { $0.id == sheet.id })?.dataRevision == sheet.dataRevision else {
                        throw SigmaError.invalid("Исходный лист изменился. Запустите анализ ещё раз.")
                    }
                    if workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
                    workspace.addResult(run)
                    dismiss()
                } catch is CancellationError {
                } catch {
                    self.error = error.localizedDescription
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func analysis(in sheet: Worksheet) throws -> Input {
        if mode.measuresDefects {
            let model: AttributeCapability.Model = mode == .binomial ? .binomial : .poisson
            guard let limit = try number(maximum, label: "Допустимая частота"), limit >= 0 else {
                throw SigmaError.invalid("Укажите допустимую частоту дефектов.")
            }
            let first = try counts(before, in: sheet)
            if comparison {
                let second = try counts(after, in: sheet)
                let firstStage = AssistantCapabilityComparison.Counts(first.0, sizes: first.1, laney: before.laney)
                let secondStage = AssistantCapabilityComparison.Counts(second.0, sizes: second.1, laney: after.laney)
                return { try AssistantCapabilityComparison.attribute(model, before: firstStage, after: secondStage,
                                                                     maximum: limit, in: sheet, cancellation: Task.checkCancellation) }
            }
            let laney = before.laney
            return { try AssistantCapability.attribute(model, counts: first.0, sizes: first.1,
                                                        maximum: limit, laney: laney, in: sheet, cancellation: Task.checkCancellation) }
        }
        var options = try NormalCapability.Options(lower: number(lower, label: "Нижняя граница допуска"),
                                                   upper: number(upper, label: "Верхняя граница допуска"),
                                                   target: number(target, label: "Цель"))
        let first = try measurements(before, in: sheet)
        if comparison {
            let second = try measurements(after, in: sheet)
            let firstStage = AssistantCapabilityComparison.Measurements(first.0, grouping: first.1, boxCox: before.boxCox)
            let secondStage = AssistantCapabilityComparison.Measurements(second.0, grouping: second.1, boxCox: after.boxCox)
            let comparisonOptions = options
            return { try AssistantCapabilityComparison.continuous(before: firstStage, after: secondStage, options: comparisonOptions,
                                                                  in: sheet, cancellation: Task.checkCancellation) }
        }
        options.boxCox = before.boxCox
        let baseline = options
        let snapshot = mode == .snapshot
        return { try AssistantCapability.continuous(first.0, grouping: first.1, snapshot: snapshot,
                                                     options: baseline, in: sheet, cancellation: Task.checkCancellation) }
    }

    private func selected(_ id: String?, label: String, in sheet: Worksheet) throws -> Column {
        guard let column = sheet.columns.first(where: { $0.id == id }) else {
            throw SigmaError.invalid("Выберите столбец «\(label)».")
        }
        return column
    }

    private func counts(_ phase: Phase, in sheet: Worksheet) throws -> (Column, AttributeCapability.Sizes) {
        let response = try selected(phase.response, label: "Число дефектов", in: sheet)
        if phase.grouping == .identifier {
            return (response, .column(try selected(phase.subgroup, label: "Размеры подгрупп", in: sheet)))
        }
        guard let value = try number(phase.size, label: "Размер подгруппы"), value > 0 else {
            throw SigmaError.invalid("Укажите положительный размер подгруппы.")
        }
        return (response, .constant(value))
    }

    private func measurements(_ phase: Phase, in sheet: Worksheet) throws -> ([Column], NormalCapability.Grouping) {
        let values = usesMultiple(phase) ? sheet.columns.filter { $0.kind == .numeric && phase.chosenColumns.contains($0.id) }
            : [try selected(phase.response, label: "Измерения", in: sheet)]
        if mode == .snapshot { return (values, .size(1)) }
        switch phase.grouping {
        case .size:
            guard let n = Int(phase.size.trimmingCharacters(in: .whitespaces)), n > 0 else {
                throw SigmaError.invalid("Размер подгруппы должен быть положительным целым числом.")
            }
            return (values, .size(n))
        case .identifier:
            return (values, .identifiers(try selected(phase.subgroup, label: "Подгруппы", in: sheet)))
        case .rows:
            return (values, .acrossRows)
        }
    }

    private func number(_ raw: String, label: String) throws -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if text.isEmpty { return nil }
        guard let number = Double(text), number.isFinite else {
            throw SigmaError.invalid("Проверьте число в поле «\(label)».")
        }
        return number
    }

    private typealias Input = @Sendable () throws -> AnalysisRun
}
