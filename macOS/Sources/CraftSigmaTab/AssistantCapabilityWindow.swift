import SigmaCore
import SwiftUI

struct AssistantCapabilityWindow: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: Workspace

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

    @State private var mode = Mode.complete
    @State private var grouping = Grouping.size
    @State private var response: String?
    @State private var subgroup: String?
    @State private var chosenColumns = Set<String>()
    @State private var size = "1"
    @State private var lower = ""
    @State private var upper = ""
    @State private var target = ""
    @State private var maximum = ""
    @State private var laney = false
    @State private var combine = false
    @State private var boxCox = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private var usesMultiple: Bool { mode == .snapshot ? combine : mode == .complete && grouping == .rows }
    private var canRun: Bool {
        !workspace.loading && workspace.sessionTask == nil && task == nil && workspace.activeSheet != nil
            && (usesMultiple ? !chosenColumns.isEmpty : response != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Сценарий", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(task != nil)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if mode == .snapshot {
                        Toggle("Объединить несколько столбцов в одну выборку", isOn: $combine)
                    } else {
                        Picker("Подгруппы", selection: $grouping) {
                            ForEach(Grouping.allCases.filter { !mode.measuresDefects || $0 != .rows }) { grouping in
                                Text(mode.measuresDefects && grouping == .identifier ? "Столбец размеров" : grouping.rawValue)
                                    .tag(grouping)
                            }
                        }
                    }
                    if usesMultiple {
                        ForEach(numeric) { column in
                            Toggle(columnLabel(column), isOn: Binding(
                                get: { chosenColumns.contains(column.id) },
                                set: { value in
                                    if value { chosenColumns.insert(column.id) }
                                    else { chosenColumns.remove(column.id) }
                                }
                            ))
                        }
                    } else {
                        columnPicker(mode.measuresDefects ? "Число дефектов" : "Измерения", selection: $response, candidates: numeric)
                    }
                    if mode != .snapshot && grouping == .size {
                        numberField("Размер подгруппы", text: $size)
                    }
                    if mode != .snapshot && grouping == .identifier {
                        columnPicker(mode.measuresDefects ? "Размеры подгрупп" : "Подгруппы", selection: $subgroup,
                                     candidates: (mode.measuresDefects ? numeric : columns).filter { $0.id != response })
                    }
                    if mode.measuresDefects {
                        numberField(mode == .binomial ? "Допустимый % дефектных изделий" : "Допустимые дефекты на единицу",
                                  text: $maximum)
                        Toggle("Использовать карту Лейни", isOn: $laney)
                    } else {
                        numberField("Нижняя граница допуска", text: $lower)
                        numberField("Верхняя граница допуска", text: $upper)
                        numberField("Цель для среднего (необязательно)", text: $target)
                        Toggle("Применить Бокса — Кокса при подтверждённой нормальности", isOn: $boxCox)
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
        .frame(width: 530, height: 405)
        .onAppear(perform: resetColumns)
        .onChange(of: workspace.activeSheetID) { resetColumns() }
        .onChange(of: workspace.projectID) { resetColumns() }
        .onChange(of: mode) { resetColumns() }
    }

    private func columnLabel(_ column: Column) -> String { "\(column.id) · \(column.name)" }

    private func columnPicker(_ label: String, selection: Binding<String?>, candidates: [Column]) -> some View {
        Picker(label, selection: selection) {
            Text("Выберите столбец").tag(nil as String?)
            ForEach(candidates) { Text(columnLabel($0)).tag(Optional($0.id)) }
        }
    }

    private func numberField(_ label: String, text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField("", text: text)
                .accessibilityLabel(label)
                .frame(width: 155)
        }
    }

    private func resetColumns() {
        error = nil
        if mode.measuresDefects {
            let names = ["Unanswered Calls", "Defects", "Defective", "Дефекты"]
            response = numeric.first(where: { candidate in
                names.contains { candidate.name.caseInsensitiveCompare($0) == .orderedSame }
            })?.id ?? numeric.first?.id
            subgroup = numeric.first { $0.id != response }?.id
            grouping = subgroup == nil ? .size : .identifier
        } else {
            response = numeric.first?.id
            subgroup = nil
            grouping = .size
        }
        chosenColumns = Set(response.map { [$0] } ?? [])
    }

    private func run() {
        error = nil
        guard workspace.commitEditing(), let sheet = workspace.activeSheet else { return }
        do {
            let input = try analysis(in: sheet)
            let project = workspace.projectID
            task = Task {
                let worker = Task.detached(priority: .userInitiated) { try input.calculate(in: sheet) }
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
        func selected(_ id: String?, label: String) throws -> Column {
            guard let column = sheet.columns.first(where: { $0.id == id }) else {
                throw SigmaError.invalid("Выберите столбец «\(label)».")
            }
            return column
        }
        if mode.measuresDefects {
            let model: AttributeCapability.Model = mode == .binomial ? .binomial : .poisson
            guard let limit = try number(maximum, label: "Допустимая частота"), limit >= 0 else {
                throw SigmaError.invalid("Укажите допустимую частоту дефектов.")
            }
            let exposure: AttributeCapability.Sizes
            if grouping == .identifier {
                exposure = .column(try selected(subgroup, label: "Размеры подгрупп"))
            } else {
                guard let value = try number(size, label: "Размер подгруппы"), value > 0 else {
                    throw SigmaError.invalid("Укажите положительный размер подгруппы.")
                }
                exposure = .constant(value)
            }
            return .attribute(model, try selected(response, label: "Число дефектов"), exposure, limit, laney)
        }
        let measurements = usesMultiple ? numeric.filter { chosenColumns.contains($0.id) }
            : [try selected(response, label: "Измерения")]
        let grouping: NormalCapability.Grouping
        if mode == .snapshot {
            grouping = .size(1)
        } else {
            switch self.grouping {
            case .size:
                guard let n = Int(size.trimmingCharacters(in: .whitespaces)), n > 0 else {
                    throw SigmaError.invalid("Размер подгруппы должен быть положительным целым числом.")
                }
                grouping = .size(n)
            case .identifier:
                grouping = .identifiers(try selected(subgroup, label: "Подгруппы"))
            case .rows:
                grouping = .acrossRows
            }
        }
        var options = try NormalCapability.Options(lower: number(lower, label: "Нижняя граница допуска"),
                                                   upper: number(upper, label: "Верхняя граница допуска"),
                                                   target: number(target, label: "Цель"))
        options.boxCox = boxCox
        return .continuous(measurements, grouping, mode == .snapshot, options)
    }

    private func number(_ raw: String, label: String) throws -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if text.isEmpty { return nil }
        guard let number = Double(text), number.isFinite else {
            throw SigmaError.invalid("Проверьте число в поле «\(label)».")
        }
        return number
    }

    private enum Input: Sendable {
        case continuous([Column], NormalCapability.Grouping, Bool, NormalCapability.Options)
        case attribute(AttributeCapability.Model, Column, AttributeCapability.Sizes, Double, Bool)

        func calculate(in sheet: Worksheet) throws -> AnalysisRun {
            switch self {
            case .continuous(let measurements, let grouping, let snapshot, let options):
                try AssistantCapability.continuous(measurements, grouping: grouping, snapshot: snapshot,
                                                    options: options, in: sheet, cancellation: Task.checkCancellation)
            case .attribute(let model, let counts, let sizes, let maximum, let laney):
                try AssistantCapability.attribute(model, counts: counts, sizes: sizes, maximum: maximum, laney: laney,
                                                   in: sheet, cancellation: Task.checkCancellation)
            }
        }
    }
}
