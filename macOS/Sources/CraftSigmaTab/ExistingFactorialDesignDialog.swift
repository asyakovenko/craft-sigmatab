import SigmaCore
import SwiftUI

struct ExistingFactorialDesignDialog: View {
    private typealias Kind = ExistingFactorialDesign.Kind

    @Bindable var workspace: Workspace
    var designKind: ExistingFactorialDesign.Kind? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var factorialKind = Kind.twoLevel
    @State private var surfaceKind = ResponseSurfaceAnalysis.Kind.centralComposite
    @State private var categorical: Set<String> = []
    @State private var selected: [String] = []
    @State private var hard: Set<String> = []
    @State private var standard = ""
    @State private var runOrder = ""
    @State private var pointType = ""
    @State private var block = ""
    @State private var wholePlots = ""
    @State private var wholeSize = ""
    @State private var coded = false
    @State private var lower: [String: String] = [:]
    @State private var upper: [String: String] = [:]
    @State private var textLevels: Set<String> = []
    @State private var defaults: [String: [Cell]] = [:]
    @State private var issue: String?

    private var sheet: Worksheet? { workspace.activeSheet }
    private var kind: Kind { designKind ?? factorialKind }
    private var surface: Bool { designKind == .responseSurface }
    private var screening: Bool { designKind == .definitiveScreening }
    private var roles: [String] { [standard, runOrder, pointType, block, kind == .splitPlot ? wholePlots : ""] }
    private var factorColumns: [Column] {
        let lookup = Dictionary(uniqueKeysWithValues: (sheet?.columns ?? []).map { ($0.id, $0) })
        return selected.compactMap { lookup[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                if surface {
                    Picker("Тип плана", selection: $surfaceKind) {
                        Text("Центральный композиционный").tag(ResponseSurfaceAnalysis.Kind.centralComposite)
                        Text("Бокса — Бенкена").tag(ResponseSurfaceAnalysis.Kind.boxBehnken)
                    }
                } else if !screening {
                    Picker("Тип плана", selection: $factorialKind) {
                        ForEach([Kind.twoLevel, .generalFull, .splitPlot], id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Section("Факторы") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach((sheet?.columns ?? []).filter { $0.kind != .dateSerial && !roles.contains($0.id) }) { column in
                                Toggle(column.id + " " + column.name, isOn: factorSelection(column.id)).toggleStyle(.checkbox)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 110)
                }
                if surface && !factorColumns.isEmpty {
                    Section("Категориальные факторы") {
                        ForEach(factorColumns) { column in
                            if column.kind == .text {
                                LabeledContent(column.name, value: "Текст")
                            } else {
                                Toggle(column.name, isOn: membership($categorical, column.id)).toggleStyle(.checkbox)
                            }
                        }
                    }
                }
                if kind == .splitPlot {
                    Section("Целые участки") {
                        ForEach(factorColumns) { column in
                            Toggle("Трудно изменять: " + column.name, isOn: membership($hard, column.id)).toggleStyle(.checkbox)
                        }
                        rolePicker("Целые участки", defaultTitle: "Задать размер", selection: $wholePlots, grouping: true)
                        if wholePlots.isEmpty { TextField("Опытов в участке", text: $wholeSize) }
                    }
                }
                Section("Столбцы плана") {
                    rolePicker("Стандартный порядок", defaultTitle: "Порядок строк", selection: $standard)
                    rolePicker("Порядок опытов", defaultTitle: "Порядок строк", selection: $runOrder)
                    rolePicker(kind == .twoLevel ? "Центральные точки" : "Тип точки", defaultTitle: "Создать столбец", selection: $pointType)
                    rolePicker("Блоки", defaultTitle: "Один блок", selection: $block, grouping: true)
                }
                if kind != .generalFull && !factorColumns.isEmpty {
                    Section("Уровни факторов") {
                        Toggle("Данные записаны в кодированных единицах", isOn: $coded)
                        ForEach(factorColumns.filter { !surface || ($0.kind == .numeric && !categorical.contains($0.id)) }) { column in
                            HStack {
                                Text(column.name).frame(minWidth: 110, alignment: .leading)
                                TextField("Нижний уровень " + column.name, text: field($lower, column.id),
                                          prompt: suggested(column.id, index: 0))
                                    .labelsHidden().accessibilityLabel("Нижний уровень " + column.name)
                                TextField("Верхний уровень " + column.name, text: field($upper, column.id),
                                          prompt: suggested(column.id, index: 1))
                                    .labelsHidden().accessibilityLabel("Верхний уровень " + column.name)
                                if !surface && coded && column.kind == .numeric {
                                    Toggle("Текст", isOn: membership($textLevels, column.id))
                                        .accessibilityLabel("Текстовые уровни " + column.name)
                                }
                            }
                        }
                    }
                }
            }.formStyle(.grouped)
            if let error = issue ?? workspace.error { Text(error).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Определить план", action: run).keyboardShortcut(.defaultAction)
                    .disabled(!(2...kind.maximumFactors).contains(selected.count) || workspace.sessionTask != nil || workspace.loading)
            }
        }
        .padding(18)
        .frame(width: 620, height: 655)
        .onAppear(perform: configure)
        .onChange(of: selected) { _, _ in updateDefaults() }
        .onChange(of: coded) { _, _ in updateDefaults() }
        .onChange(of: kind) { _, _ in updateDefaults() }
    }

    private func rolePicker(_ label: String, defaultTitle: String, selection: Binding<String>, grouping: Bool = false) -> some View {
        Picker(label, selection: selection) {
            Text(defaultTitle).tag("")
            ForEach((sheet?.columns ?? []).filter {
                (grouping ? $0.kind != .dateSerial : $0.kind == .numeric)
                    && !selected.contains($0.id) && (!roles.contains($0.id) || $0.id == selection.wrappedValue)
            }) { column in
                Text(column.id + " " + column.name).tag(column.id)
            }
        }
    }

    private func factorSelection(_ id: String) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { checked in
            if checked {
                if !selected.contains(id) { selected.append(id) }
            } else {
                selected.removeAll { $0 == id }
                hard.remove(id)
                categorical.remove(id)
            }
        })
    }

    private func membership(_ values: Binding<Set<String>>, _ id: String) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(id) }, set: { checked in
            if checked { values.wrappedValue.insert(id) }
            else { values.wrappedValue.remove(id) }
        })
    }

    private func field(_ values: Binding<[String: String]>, _ id: String) -> Binding<String> {
        Binding(get: { values.wrappedValue[id, default: ""] }, set: { values.wrappedValue[id] = $0 })
    }

    private func suggested(_ id: String, index: Int) -> Text? {
        guard let levels = defaults[id], levels.indices.contains(index), !(coded && textLevels.contains(id)) else { return nil }
        return Text(levels[index].editingText)
    }

    private func updateDefaults() {
        defaults = Dictionary(uniqueKeysWithValues: factorColumns.map {
            ($0.id, ExistingFactorialDesign.suggestedLevels(for: $0, kind: kind, coded: coded))
        })
    }

    private func configure() {
        if surface, let previous = sheet?.responseSurfacePlan, previous.kind != .definitiveScreening {
            surfaceKind = previous.kind
            categorical = previous.categorical
        }
        let design = if let plan = sheet?.responseSurfacePlan, surface || screening {
            (plan.kind == .definitiveScreening) == screening ? plan.columns : nil
        } else {
            surface || screening ? nil : sheet?.factorialLayout
        }
        if let design {
            if designKind == nil {
                factorialKind = design.splitPlot != nil ? .splitPlot : design.isGeneralFull == true ? .generalFull : .twoLevel
            }
            selected = design.factors
            standard = design.standardOrder ?? ""
            runOrder = design.runOrder ?? ""
            pointType = design.center ?? ""
            block = design.block ?? ""
            coded = design.coded
            if let split = design.splitPlot {
                hard = Set(split.hardToChange)
                wholePlots = split.wholePlots
            }
            for column in factorColumns {
                if surface && (column.kind == .text || categorical.contains(column.id)) { continue }
                guard let pair = design.levels[column.id], pair.count == 2 else { continue }
                lower[column.id] = pair[0].editingText
                upper[column.id] = pair[1].editingText
                if column.kind == .numeric && pair[0].number == nil { textLevels.insert(column.id) }
            }
        }
        updateDefaults()
    }

    private func run() {
        guard workspace.commitEditing(), let sheet else { return }
        do {
            var options = ExistingFactorialDesign.Options(kind: kind, factors: selected)
            options.standardOrder = standard.isEmpty ? nil : standard
            options.runOrder = runOrder.isEmpty ? nil : runOrder
            options.pointType = pointType.isEmpty ? nil : pointType
            options.block = block.isEmpty ? nil : block
            if surface {
                options.surfaceKind = surfaceKind
                options.categorical = categorical.intersection(selected)
            }
            if kind == .splitPlot {
                options.hardToChange = selected.filter(hard.contains)
                options.wholePlots = wholePlots.isEmpty ? nil : wholePlots
                options.wholePlotSize = wholePlots.isEmpty ? Int(wholeSize.trimmingCharacters(in: .whitespaces)) : nil
            }
            if kind == .generalFull, let previous = sheet.factorialLayout, previous.isGeneralFull == true, previous.coded {
                options.coded = true
                options.levels = previous.levels.filter { selected.contains($0.key) }
            } else if kind != .generalFull {
                options.coded = coded
                for column in factorColumns {
                    if surface && (column.kind == .text || categorical.contains(column.id)) { continue }
                    let text = column.kind == .text || (coded && textLevels.contains(column.id))
                    let entered = [lower[column.id, default: ""], upper[column.id, default: ""]]
                    options.levels[column.id] = try entered.enumerated().map { index, raw in
                        let value = raw.trimmingCharacters(in: .whitespaces)
                        if value.isEmpty, let pair = defaults[column.id], pair.indices.contains(index),
                           text == (pair[index].number == nil) { return pair[index] }
                        if !value.isEmpty {
                            if text { return .text(raw) }
                            if let number = Double(value.replacingOccurrences(of: ",", with: ".")), number.isFinite { return .number(number) }
                        }
                        throw SigmaError.invalid("Укажите нижний и верхний уровни для «\(column.name)».")
                    }
                }
            }
            let updated = try ExistingFactorialDesign.define(in: sheet, options: options)
            workspace.error = nil
            let action = surface ? ExistingFactorialDesign.surfaceTitle
                : screening ? ExistingFactorialDesign.screeningTitle : ExistingFactorialDesign.title
            workspace.changeWorkbook(action) { book in
                try book.replaceSheet(updated)
                return updated.id
            }
            if workspace.error == nil { dismiss() }
        } catch {
            issue = error.localizedDescription
        }
    }
}
