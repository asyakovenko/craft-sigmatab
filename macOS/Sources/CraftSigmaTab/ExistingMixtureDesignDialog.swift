import SigmaCore
import SwiftUI

struct ExistingMixtureDesignDialog: View {
    private struct ConstraintInput: Identifiable {
        let id = UUID()
        var lower = ""
        var coefficients = ""
        var upper = ""
    }

    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selectedComponents: Set<String> = []
    @State private var selectedProcess: Set<String> = []
    @State private var amount = ""
    @State private var boundsTotal: Double?
    @State private var standard = ""
    @State private var runOrder = ""
    @State private var pointType = ""
    @State private var block = ""
    @State private var lower: [String: String] = [:]
    @State private var upper: [String: String] = [:]
    @State private var defaults: [String: ClosedRange<Double>] = [:]
    @State private var showProcess = false
    @State private var showRoles = false
    @State private var showConstraints = false
    @State private var constraints: [ConstraintInput] = []
    @State private var storeParameters = false
    @State private var issue: String?

    private var sheet: Worksheet? { workspace.activeSheet }
    private var numeric: [Column] { sheet?.columns.filter { $0.kind == .numeric } ?? [] }
    private var componentColumns: [Column] {
        let original = sheet?.mixturePlan?.components ?? []
        let byID = Dictionary(uniqueKeysWithValues: numeric.map { ($0.id, $0) })
        return (original.compactMap { byID[$0] } + numeric.filter { !original.contains($0.id) })
            .filter { selectedComponents.contains($0.id) }
    }
    private var roleIDs: Set<String> { Set([standard, runOrder, pointType, block].filter { !$0.isEmpty }) }
    private var amountCandidates: [Column] { numeric.filter { !selectedComponents.contains($0.id) && !roleIDs.contains($0.id) } }
    private var amountValues: [Double] {
        Set(amountCandidates.first { $0.id == amount }?.values.compactMap(\.number) ?? []).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Section("Компоненты") {
                    columnList(numeric.filter { $0.id != amount && !roleIDs.contains($0.id) && !selectedProcess.contains($0.id) },
                               selected: $selectedComponents)
                }
                Section("Количество и процессные переменные") {
                    Picker("Количество смеси", selection: $amount) {
                        Text("Постоянное по сумме компонентов").tag("")
                        ForEach(amountCandidates) { column in Text(column.name).tag(column.id) }
                    }.disabled(!selectedProcess.isEmpty)
                    if amount.isEmpty {
                        sectionToggle("Процессные переменные", isOn: $showProcess)
                        if showProcess {
                            columnList(sheet?.columns.filter {
                                $0.kind != .dateSerial && !selectedComponents.contains($0.id) && !roleIDs.contains($0.id)
                            } ?? [], selected: $selectedProcess)
                        }
                    } else if !amountValues.isEmpty && amountValues.count <= 5 {
                        Picker("Количество, которому соответствуют границы", selection: $boundsTotal) {
                            Text("Наименьшее").tag(nil as Double?)
                            ForEach(amountValues, id: \.self) { value in
                                Text(Cell.number(value).text).tag(Optional(value))
                            }
                        }
                    }
                }
                sectionToggle("Столбцы плана", isOn: $showRoles)
                if showRoles {
                    rolePicker("Стандартный порядок", placeholder: "Порядок строк", selection: $standard)
                    rolePicker("Порядок опытов", placeholder: "Порядок строк", selection: $runOrder)
                    rolePicker("Тип точки", placeholder: "Создать столбец", selection: $pointType)
                    rolePicker("Блоки", placeholder: "Один блок", selection: $block)
                }
                if !componentColumns.isEmpty {
                    Section("Границы компонентов") { boundsGrid }
                    sectionToggle("Линейные ограничения", isOn: $showConstraints)
                    if showConstraints { constraintFields }
                    Toggle("Сохранить параметры плана в столбцы", isOn: $storeParameters)
                }
            }.formStyle(.grouped)
            if let error = issue ?? workspace.error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Определить план", action: run).keyboardShortcut(.defaultAction)
                    .disabled(componentColumns.count < 2 || componentColumns.count > 20 || workspace.sessionTask != nil || workspace.loading)
            }
        }
        .padding(18)
        .frame(width: 620, height: 655)
        .onAppear(perform: configure)
        .onChange(of: selectedComponents) { _, _ in updateDefaults() }
        .onChange(of: amount) { _, _ in
            if let boundsTotal, !amountValues.contains(boundsTotal) { self.boundsTotal = nil }
        }
    }

    private var boundsGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            GridRow {
                Text("Компонент").font(.caption)
                Text("Нижняя граница").font(.caption)
                Text("Верхняя граница").font(.caption)
            }
            ForEach(componentColumns) { column in
                GridRow {
                    Text(column.name)
                    TextField("Нижняя граница " + column.name, text: bound($lower, id: column.id),
                              prompt: defaults[column.id].map { Text(Cell.number($0.lowerBound).text) })
                        .labelsHidden().accessibilityLabel("Нижняя граница " + column.name)
                    TextField("Верхняя граница " + column.name, text: bound($upper, id: column.id),
                              prompt: defaults[column.id].map { Text(Cell.number($0.upperBound).text) })
                        .labelsHidden().accessibilityLabel("Верхняя граница " + column.name)
                }
            }
        }.textFieldStyle(.roundedBorder)
    }

    private var constraintFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !constraints.isEmpty {
                Text("Порядок коэффициентов: " + componentColumns.map(\.name).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach($constraints) { $rule in
                HStack(spacing: 7) {
                    TextField("Нижняя граница ограничения", text: $rule.lower, prompt: Text("Нижняя"))
                        .accessibilityLabel("Нижняя граница ограничения").frame(width: 80)
                    TextField("Коэффициенты", text: $rule.coefficients, prompt: Text("Коэффициенты через пробел"))
                        .accessibilityLabel("Коэффициенты")
                    TextField("Верхняя граница ограничения", text: $rule.upper, prompt: Text("Верхняя"))
                        .accessibilityLabel("Верхняя граница ограничения").frame(width: 80)
                    Button {
                        constraints.removeAll { $0.id == rule.id }
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).accessibilityLabel("Удалить ограничение")
                }.textFieldStyle(.roundedBorder).labelsHidden()
            }
            Button("Добавить ограничение") { constraints.append(ConstraintInput()) }
                .disabled(constraints.count >= 10)
        }
    }

    private func sectionToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn).toggleStyle(.checkbox).accessibilityLabel(title)
    }

    private func columnList(_ columns: [Column], selected: Binding<Set<String>>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(columns) { column in
                    Toggle(column.name, isOn: Binding(get: { selected.wrappedValue.contains(column.id) }, set: { value in
                        if value { selected.wrappedValue.insert(column.id) }
                        else { selected.wrappedValue.remove(column.id) }
                    })).toggleStyle(.checkbox)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 113)
    }

    private func rolePicker(_ title: String, placeholder: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text(placeholder).tag("")
            ForEach(numeric.filter { column in
                !selectedComponents.contains(column.id) && !selectedProcess.contains(column.id) && column.id != amount
                    && (!roleIDs.contains(column.id) || column.id == selection.wrappedValue)
            }) { column in Text(column.name).tag(column.id) }
        }
    }

    private func bound(_ source: Binding<[String: String]>, id: String) -> Binding<String> {
        Binding(get: { source.wrappedValue[id, default: ""] }, set: { source.wrappedValue[id] = $0 })
    }

    private func updateDefaults() {
        defaults = Dictionary(uniqueKeysWithValues: componentColumns.compactMap { column in
            let values = column.values.compactMap(\.number).filter(\.isFinite)
            guard let low = values.min(), let high = values.max() else { return nil }
            return (column.id, low...high)
        })
    }

    private func configure() {
        func suggested(_ names: [String]) -> String {
            let found = numeric.filter { names.contains($0.name.lowercased()) }
            return found.count == 1 ? (found.first?.id ?? "") : ""
        }
        if let layout = sheet?.mixturePlan {
            selectedComponents = Set(layout.components)
            selectedProcess = Set(layout.process)
            showProcess = !layout.process.isEmpty
            showConstraints = !layout.constraints.isEmpty
            amount = layout.amount ?? ""
            boundsTotal = layout.total.first
            standard = layout.standardOrder
            runOrder = layout.runOrder
            pointType = layout.pointType
            block = layout.block
            lower = Dictionary(uniqueKeysWithValues: zip(layout.components, layout.lower.map { Cell.number($0).text }))
            upper = Dictionary(uniqueKeysWithValues: zip(layout.components, layout.upper.map { Cell.number($0).text }))
            constraints = layout.constraints.map { item in
                .init(lower: item.lower.map { Cell.number($0).text } ?? "",
                      coefficients: item.coefficients.map { Cell.number($0).text }.joined(separator: " "),
                      upper: item.upper.map { Cell.number($0).text } ?? "")
            }
        } else {
            standard = suggested(["stdorder", "standard order", "стандартный порядок"])
            runOrder = suggested(["runorder", "run order", "порядок опытов"])
            pointType = suggested(["pttype", "point type", "тип точки"])
            block = suggested(["blocks", "блоки"])
        }
        updateDefaults()
    }

    private func run() {
        guard workspace.commitEditing(), let sheet else { return }
        do {
            func parse(_ text: String) throws -> Double? {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, value != "*" else { return nil }
                guard let number = Double(value.replacingOccurrences(of: ",", with: ".")), number.isFinite else {
                    throw SigmaError.invalid("Проверьте числовое значение «\(value)».")
                }
                return number
            }
            func values(_ fields: [String: String], upper: Bool) throws -> [Double] {
                try componentColumns.map { column in
                    if let specified = try parse(fields[column.id, default: ""]) { return specified }
                    guard let range = defaults[column.id] else {
                        throw SigmaError.invalid("Задайте числовые границы для «\(column.name)».")
                    }
                    return upper ? range.upperBound : range.lowerBound
                }
            }
            var options = MixtureDesign.Existing(components: componentColumns.map(\.id))
            options.process = sheet.columns.map(\.id).filter(selectedProcess.contains)
            options.amount = amount.isEmpty ? nil : amount
            options.boundsTotal = options.amount == nil ? nil : boundsTotal
            options.standardOrder = standard.isEmpty ? nil : standard
            options.runOrder = runOrder.isEmpty ? nil : runOrder
            options.pointType = pointType.isEmpty ? nil : pointType
            options.block = block.isEmpty ? nil : block
            options.lower = try values(lower, upper: false)
            options.upper = try values(upper, upper: true)
            options.constraints = try constraints.map { row in
                let entries = row.coefficients.split(whereSeparator: \.isWhitespace)
                let coefficients = try entries.compactMap { try parse(String($0)) }
                guard coefficients.count == entries.count, coefficients.count == componentColumns.count else {
                    throw SigmaError.invalid("Укажите по одному коэффициенту для каждого компонента.")
                }
                return try .init(lower: parse(row.lower), coefficients: coefficients, upper: parse(row.upper))
            }
            options.storeParameters = storeParameters
            let updated = try MixtureDesign.define(in: sheet, options: options)
            workspace.error = nil
            workspace.changeWorkbook(MixtureDesign.customTitle) { workbook in
                try workbook.replaceSheet(updated)
                return updated.id
            }
            if workspace.error == nil { dismiss() }
        } catch {
            issue = error.localizedDescription
        }
    }
}
