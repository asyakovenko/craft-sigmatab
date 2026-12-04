import SigmaCore
import SwiftUI

struct AssistantControlComparisonWindow: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    private struct Selection {
        var response: String?
        var sizeColumn: String?
        var size = ""
        var usesSizeColumn = false
    }

    @State private var kind = AssistantControlComparison.Kind.individuals
    @State private var stacked = false
    @State private var before = Selection()
    @State private var after = Selection()
    @State private var stage: String?
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Контрольная карта", selection: $kind) {
                    ForEach(AssistantControlComparison.Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Расположение данных", selection: $stacked) {
                    Text("Отдельные столбцы").tag(false)
                    Text("Один столбец и метки этапов").tag(true)
                }
                if stacked {
                    inputs($before, heading: "Данные")
                    choose("Столбец этапов", selection: $stage, from: columns.filter { $0.id != before.response })
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        GroupBox("До") { inputs($before, heading: "До") }
                        GroupBox("После") { inputs($after, heading: "После") }
                    }
                }
            }
            .disabled(task != nil)
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
            HStack {
                if task != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(task != nil || workspace.loading || workspace.sessionTask != nil || before.response == nil
                              || (stacked ? stage == nil : after.response == nil))
            }
        }
        .padding(20)
        .frame(width: 735, height: 315)
        .onAppear(perform: reset)
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: kind) {
            before.size = defaultSize
            after.size = defaultSize
        }
        .onDisappear { task?.cancel() }
    }

    private var defaultSize: String { kind.usesCounts ? "100" : "4" }

    private func inputs(_ selection: Binding<Selection>, heading: String) -> some View {
        let field = kind == .proportion ? "Дефектные изделия" : kind == .defects ? "Число дефектов" : "Измерения"
        return VStack(alignment: .leading, spacing: 10) {
            choose(field, selection: selection.response, from: numeric)
                .accessibilityLabel("\(heading) · \(field)")
            if kind.needsSize {
                Picker("Подгруппы", selection: selection.usesSizeColumn) {
                    Text("Постоянный размер").tag(false)
                    Text(kind.usesCounts ? "Столбец размеров" : "Столбец идентификаторов").tag(true)
                }
                .accessibilityLabel("\(heading) · Подгруппы")
                if selection.wrappedValue.usesSizeColumn {
                    let candidates = (kind.usesCounts ? numeric : columns).filter { $0.id != selection.wrappedValue.response }
                    choose(kind.usesCounts ? "Размеры" : "Идентификаторы", selection: selection.sizeColumn, from: candidates)
                        .accessibilityLabel("\(heading) · Столбец подгрупп")
                } else {
                    TextField("Размер подгруппы", text: selection.size)
                        .accessibilityLabel("\(heading) · Размер подгруппы")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choose(_ title: String, selection: Binding<String?>, from candidates: [Column]) -> some View {
        Picker(title, selection: selection) {
            Text("Выберите столбец").tag(nil as String?)
            ForEach(candidates) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
        }
    }

    private func reset() {
        before = Selection(response: numeric.first?.id, size: defaultSize)
        after = Selection(response: numeric.dropFirst().first?.id, size: defaultSize)
        stage = columns.first { $0.kind == .text }?.id
        error = nil
    }

    private func sample(_ selection: Selection, in sheet: Worksheet) throws -> AssistantControlComparison.Sample {
        guard let response = sheet.columns.first(where: { $0.id == selection.response }) else {
            throw SigmaError.invalid("Выберите столбцы данных.")
        }
        let size: AttributeCapability.Sizes?
        if !kind.needsSize {
            size = nil
        } else if selection.usesSizeColumn {
            guard let values = sheet.columns.first(where: { $0.id == selection.sizeColumn }) else {
                throw SigmaError.invalid("Выберите столбец подгрупп.")
            }
            size = .column(values)
        } else {
            let text = selection.size.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard let value = Double(text), value > 0, value.isFinite else {
                throw SigmaError.invalid("Укажите положительный размер подгруппы.")
            }
            size = .constant(value)
        }
        return .init(response, size: size)
    }

    private func run() {
        error = nil
        guard workspace.commitEditing(), let sheet = workspace.activeSheet else { return }
        do {
            let first = try sample(before, in: sheet)
            let input: AssistantControlComparison.Input
            if stacked {
                guard let stages = sheet.columns.first(where: { $0.id == stage }) else {
                    throw SigmaError.invalid("Выберите столбец этапов.")
                }
                input = .stacked(first, stage: stages)
            } else {
                input = .separate(before: first, after: try sample(after, in: sheet))
            }
            let project = workspace.projectID
            let kind = kind
            task = Task {
                let worker = Task.detached(priority: .userInitiated) {
                    try AssistantControlComparison.report(kind, input: input, in: sheet, cancellation: Task.checkCancellation)
                }
                defer { task = nil }
                do {
                    let report = try await withTaskCancellationHandler {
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
                    workspace.addResult(report)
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
}
