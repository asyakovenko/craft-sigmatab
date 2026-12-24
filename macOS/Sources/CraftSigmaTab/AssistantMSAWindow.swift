import SigmaCore
import SwiftUI

struct AssistantMSAWindow: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: Workspace

    private enum Operation: String, CaseIterable, Identifiable {
        case measurementPlan = "Создать лист Gage R&R"
        case crossed = "Перекрёстное исследование Gage R&R"
        case attributePlan = "Создать лист атрибутивных оценок"
        case attribute = "Анализ атрибутивных оценок"

        var id: Self { self }
        var makesWorksheet: Bool { self == .measurementPlan || self == .attributePlan }
    }

    private enum Specification: String, CaseIterable, Identifiable {
        case none = "Без допуска"
        case width = "Ширина допуска"
        case limits = "Границы допуска"
        var id: Self { self }
    }

    @State private var operation = Operation.crossed
    @State private var measurementPlan = GageWorksheetFields.Form()
    @State private var attributePlan = GageWorksheetFields.Form()
    @State private var parts: String?
    @State private var operators: String?
    @State private var response: String?
    @State private var trial: String?
    @State private var standard: String?
    @State private var good: Cell?
    @State private var specification = Specification.none
    @State private var tolerance = ""
    @State private var lowerSpec = ""
    @State private var upperSpec = ""
    @State private var historicalSigma = ""
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var labels: [Column] { columns.filter { $0.kind != .dateSerial } }
    private var standards: [Cell] {
        guard operation == .attribute, let standard, let column = columns.first(where: { $0.id == standard }) else {
            return []
        }
        var levels = Set<Cell>()
        for value in column.values where value != .missing {
            levels.insert(value)
            if levels.count > 2 { return [] }
        }
        return levels.sorted { $0.text < $1.text }
    }
    private var ready: Bool {
        guard workspace.activeSheet != nil, task == nil, !workspace.loading, workspace.sessionTask == nil else { return false }
        if operation.makesWorksheet { return true }
        guard parts != nil, operators != nil, response != nil else { return false }
        return operation != .attribute || (trial != nil && standard != nil && good != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Сценарий", selection: $operation) {
                ForEach(Operation.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(task != nil)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch operation {
                    case .measurementPlan:
                        GageWorksheetFields(form: $measurementPlan, study: .measurement, columns: labels)
                    case .attributePlan:
                        GageWorksheetFields(form: $attributePlan, study: .attribute, columns: labels)
                    case .crossed, .attribute:
                        analysisFields
                    }
                }
                .disabled(task != nil)
            }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if task != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(operation.makesWorksheet ? "Создать лист" : "Рассчитать", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
            }
        }
        .padding(20)
        .frame(width: 520, height: 400)
        .onAppear(perform: selectColumns)
        .onChange(of: workspace.activeSheetID) { selectColumns() }
        .onChange(of: workspace.projectID) { selectColumns() }
        .onChange(of: operation) { selectColumns() }
        .onChange(of: standard) { good = nil }
        .onDisappear { task?.cancel() }
    }

    private var analysisFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            columnPicker(operation == .attribute ? "Образец" : "Деталь", selection: $parts, from: labels)
            columnPicker(operation == .attribute ? "Эксперт" : "Оператор", selection: $operators, from: labels)
            if operation == .attribute {
                columnPicker("Испытание", selection: $trial, from: labels)
                columnPicker("Оценка", selection: $response, from: labels)
                columnPicker("Эталон", selection: $standard, from: labels)
                Picker("Годный образец", selection: $good) {
                    Text("Выберите категорию").tag(nil as Cell?)
                    ForEach(standards, id: \.self) { Text($0.text).tag(Optional($0)) }
                }
                .disabled(standards.count != 2)
            } else {
                columnPicker("Измерение", selection: $response, from: columns.filter { $0.kind == .numeric })
                TextField("Историческое σ процесса", text: $historicalSigma, prompt: Text("По деталям исследования"))
                Picker("Допуск процесса", selection: $specification) {
                    ForEach(Specification.allCases) { Text($0.rawValue).tag($0) }
                }
                if specification == .width {
                    TextField("Ширина допуска", text: $tolerance)
                } else if specification == .limits {
                    TextField("Нижняя граница", text: $lowerSpec)
                    TextField("Верхняя граница", text: $upperSpec)
                }
            }
        }
    }

    private func columnPicker(_ label: String, selection: Binding<String?>, from columns: [Column]) -> some View {
        Picker(label, selection: selection) {
            Text("Выберите столбец").tag(nil as String?)
            ForEach(columns) { column in
                Text("\(column.id) · \(column.name)").tag(Optional(column.id))
            }
        }
    }

    private func selectColumns() {
        error = nil
        parts = Self.column(in: labels, named: ["Деталь", "Образец", "Part", "Parts", "Item", "Sample"])
        operators = Self.column(in: labels, named: ["Оператор", "Эксперт", "Operator", "Operators", "Appraiser"])
        trial = Self.column(in: labels, named: ["Испытание", "Повтор", "Trial", "Trials", "Replicate"])
        standard = Self.column(in: labels, named: ["Эталон", "Standard", "Reference"])
        response = operation == .attribute ? Self.column(in: labels, named: ["Оценка", "Rating", "Response", "Assessment"])
            : Self.column(in: labels, named: ["Измерение", "Measurement", "Measurements", "Response"], kind: .numeric)
        good = nil
    }

    static func column(in labels: [Column], named names: [String], kind: Column.Kind? = nil) -> String? {
        let matches = labels.filter { candidate in
            (kind == nil || candidate.kind == kind) && names.contains { candidate.name.caseInsensitiveCompare($0) == .orderedSame }
        }
        return matches.count == 1 ? matches[0].id : nil
    }

    private func run() {
        error = nil
        guard workspace.commitEditing(), let sheet = workspace.activeSheet else { return }
        do {
            if operation.makesWorksheet {
                let isAttribute = operation == .attributePlan
                let study: GageWorksheet.Study = isAttribute ? .attribute : .measurement
                let form = isAttribute ? attributePlan : measurementPlan
                let columns = try form.plan(study: study, in: sheet).worksheetColumns(includeTrialNumber: isAttribute)
                workspace.saveResultSheet(study.title, columns)
                dismiss()
                return
            }
            let inputs = try analysisInputs(in: sheet)
            let projectID = workspace.projectID
            task = Task {
                let worker = Task.detached(priority: .userInitiated) { try inputs.calculate(in: sheet) }
                defer { task = nil }
                do {
                    let output = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                    guard workspace.projectID == projectID,
                          workspace.project?.workbook.sheets.first(where: { $0.id == sheet.id })?.dataRevision == sheet.dataRevision else {
                        throw SigmaError.invalid("Исходный лист изменился. Запустите анализ ещё раз.")
                    }
                    if workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
                    workspace.addResult(output)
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

    private func analysisInputs(in sheet: Worksheet) throws -> Input {
        func column(_ id: String?) throws -> Column {
            guard let column = sheet.columns.first(where: { $0.id == id }) else {
                throw SigmaError.invalid("Выберите столбцы для анализа.")
            }
            return column
        }
        switch operation {
        case .attribute:
            guard let good else { throw SigmaError.invalid("Укажите категорию годных образцов.") }
            return try .attribute(column(parts), column(operators), column(trial), column(response), column(standard), good)
        default:
            var options = GageInputs()
            options.historicalSigma = try number(historicalSigma, label: "Историческое σ процесса", positive: true)
            switch specification {
            case .none: break
            case .width:
                guard let width = try number(tolerance, label: "Ширина допуска", positive: true) else {
                    throw SigmaError.invalid("Укажите ширину допуска.")
                }
                options.tolerance = width
            case .limits:
                options.lower = try number(lowerSpec, label: "Нижняя граница")
                options.upper = try number(upperSpec, label: "Верхняя граница")
                guard options.lower != nil || options.upper != nil else {
                    throw SigmaError.invalid("Укажите хотя бы одну границу допуска.")
                }
            }
            return try .crossed(column(parts), column(operators), column(response), options)
        }
    }

    private func number(_ value: String, label: String, positive: Bool = false) throws -> Double? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !text.isEmpty else { return nil }
        guard let number = Double(text), number.isFinite, !positive || number > 0 else {
            throw SigmaError.invalid("Проверьте число в поле «\(label)».")
        }
        return number
    }

    private struct GageInputs: Sendable {
        var tolerance: Double?
        var lower: Double?
        var upper: Double?
        var historicalSigma: Double?
    }

    private enum Input: Sendable {
        case crossed(Column, Column, Column, GageInputs)
        case attribute(Column, Column, Column, Column, Column, Cell)

        func calculate(in sheet: Worksheet) throws -> AnalysisRun {
            switch self {
            case .crossed(let parts, let operators, let response, let options):
                try AssistantMSA.crossed(parts: parts, operators: operators, measurements: response,
                                         tolerance: options.tolerance, lowerSpec: options.lower, upperSpec: options.upper,
                                         historicalSigma: options.historicalSigma, in: sheet,
                                         cancellation: Task.checkCancellation)
            case .attribute(let samples, let experts, let trials, let ratings, let standard, let good):
                try AssistantMSA.attribute(samples: samples, appraisers: experts, trials: trials, ratings: ratings,
                                           standard: standard, good: good, in: sheet, cancellation: Task.checkCancellation)
            }
        }
    }
}
