import SigmaCore
import SwiftUI

struct ConditionalFormatDialog: View {
    enum Group: String, CaseIterable {
        case cells = "Выделить ячейки", ranks = "Наибольшие и наименьшие", pareto = "Парето"
        case statistical = "Статистические"

        var operations: [Operation] {
            switch self {
            case .cells: [.missing, .greater, .less, .between, .outside, .equal, .list, .contains, .date]
            case .ranks: [.highest, .highestPercent, .lowest, .lowestPercent]
            case .pareto: [.mostFrequent, .mostFrequentPercent, .leastFrequent, .leastFrequentPercent]
            case .statistical: [.outlier, .control, .specification, .largeResidual, .unusualPredictors]
            }
        }
    }

    enum Operation: String, Codable, Hashable, Identifiable {
        case missing, greater, less, between, outside, equal, list, contains, date
        case highest, highestPercent, lowest, lowestPercent
        case mostFrequent, mostFrequentPercent, leastFrequent, leastFrequentPercent
        case outlier, control, specification, largeResidual, unusualPredictors

        var id: Self { self }

        var criterion: WorksheetConditionalFormat.Criterion {
            switch self {
            case .missing: .missing
            case .greater: .greater
            case .less: .less
            case .between: .between
            case .outside: .outside
            case .equal: .equal
            case .list: .matches
            case .contains: .contains
            case .date: .today
            case .highest: .highest
            case .highestPercent: .highestPercent
            case .lowest: .lowest
            case .lowestPercent: .lowestPercent
            case .mostFrequent: .mostFrequent
            case .mostFrequentPercent: .mostFrequentPercent
            case .leastFrequent: .leastFrequent
            case .leastFrequentPercent: .leastFrequentPercent
            case .outlier: .outlier
            case .control: .control
            case .specification: .specification
            case .largeResidual: .largeResidual
            case .unusualPredictors: .unusualPredictors
            }
        }

        var title: String {
            switch self {
            case .date: "Дата в периоде"
            case .list: "Совпадение со списком"
            default: criterion.title
            }
        }

        func accepts(_ column: Column, in sheet: Worksheet, models: [AnalysisRun]) -> Bool {
            switch self {
            case .contains: column.kind == .text
            case .date: column.kind == .dateSerial
            case .largeResidual, .unusualPredictors:
                column.kind != .text && sheet.hasConditionalFormattingModel(for: column, models: models)
            case .highest, .highestPercent, .lowest, .lowestPercent, .outlier, .control, .specification: column.kind != .text
            default: true
            }
        }

        var initialNumber: String {
            switch self {
            case .mostFrequent, .leastFrequent: "10"
            case .mostFrequentPercent: "80"
            case .leastFrequentPercent: "20"
            case .largeResidual: "2"
            default: ""
            }
        }

        var maximum: Int {
            switch self {
            case .highestPercent, .lowestPercent, .mostFrequentPercent, .leastFrequentPercent: 100
            case .mostFrequent, .leastFrequent: 1000
            default: Int.max
            }
        }
    }

    private enum Preset: String, CaseIterable {
        case red = "Красная подсветка"
        case green = "Зелёная подсветка"
        case yellow = "Жёлтая подсветка"
        case redText = "Красный текст"
        case custom = "Вручную"
    }

    let workspace: Workspace
    let operation: Operation
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var lower = ""
    @State private var upper = ""
    @State private var number = ""
    @State private var outlierByDeviation = false
    @State private var deviations = "3"
    @State private var attributeData = false
    @State private var dateRange = WorksheetConditionalFormat.Criterion.today
    @State private var fromColumn = true
    @State private var invert = false
    @State private var listSource = ""
    @State private var list = ""
    @State private var preset = Preset.red
    @State private var fill = 115
    @State private var textColor = 16
    @State private var bold = false
    @State private var italic = false
    @State private var underline = false
    @State private var submitting = false

    private var columns: [Column] { workspace.activeSheet?.columns.filter { !$0.isHidden } ?? [] }

    var body: some View {
        let candidates = workspace.activeSheet.map { sheet in
            columns.filter { operation.accepts($0, in: sheet, models: workspace.project?.runs ?? []) }
        } ?? []
        let active = candidates.first { $0.id == source }
        let command = active.flatMap(makeCommand)
        VStack(alignment: .leading, spacing: 14) {
            Text(operation.title).font(.headline)
            Form {
                Picker("Столбец", selection: $source) {
                    Text("Выберите столбец").tag("")
                    ForEach(candidates) { Text(label($0)).tag($0.id) }
                }
                inputs(kind: active?.kind)
                Picker("Стиль", selection: $preset) {
                    ForEach(Preset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if preset == .custom {
                    ConditionalFormatColorPicker(label: "Заливка", selected: $fill)
                    ConditionalFormatColorPicker(label: "Цвет текста", selected: $textColor)
                    HStack {
                        Toggle("Полужирный", isOn: $bold)
                        Toggle("Курсив", isOn: $italic)
                        Toggle("Подчёркнутый", isOn: $underline)
                    }
                }
            }
            if submitting, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismiss() }
                Button("Применить") {
                    guard let command, workspace.sessionTask == nil else { return }
                    submitting = true
                    workspace.runSession(command, action: "Условное форматирование")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            source = candidates.first?.id ?? ""
            if number.isEmpty { number = operation.initialNumber }
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitting, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismiss() }
        }
    }

    @ViewBuilder private func inputs(kind: Column.Kind?) -> some View {
        switch operation {
        case .missing:
            EmptyView()
        case .greater, .less, .equal, .contains:
            TextField(operation == .contains ? "Текст" : "Значение", text: $lower)
        case .between, .outside:
            TextField("Нижняя граница", text: $lower)
            TextField("Верхняя граница", text: $upper)
        case .list:
            Toggle("Выделить несовпадающие ячейки", isOn: $invert)
            Picker("Источник списка", selection: $fromColumn) {
                Text("Столбец").tag(true)
                Text("Введённые значения").tag(false)
            }
            if fromColumn {
                Picker("Столбец списка", selection: $listSource) {
                    Text("Выберите столбец").tag("")
                    ForEach(columns.filter { $0.kind == kind }) { Text(label($0)).tag($0.id) }
                }
            } else {
                Text("По одному значению в строке").foregroundStyle(.secondary)
                TextEditor(text: $list).font(.body.monospaced()).frame(height: 67)
                    .accessibilityLabel("Список значений")
            }
        case .date:
            Picker("Период", selection: $dateRange) {
                ForEach(WorksheetConditionalFormat.Criterion.dateCriteria, id: \.self) { Text($0.title).tag($0) }
            }
            if dateRange == .lastDays { TextField("Количество дней", text: $number) }
        case .highest, .lowest:
            TextField("Количество значений", text: $number)
        case .highestPercent, .lowestPercent:
            TextField("Процент", text: $number)
        case .mostFrequent, .leastFrequent:
            TextField("Количество уникальных значений", text: $number)
        case .mostFrequentPercent, .leastFrequentPercent:
            TextField("Процент ячеек для выделения", text: $number)
        case .outlier:
            Picker("Критерий выброса", selection: $outlierByDeviation) {
                Text("Диаграмма размаха").tag(false)
                Text("Стандартные отклонения").tag(true)
            }
            if outlierByDeviation { TextField("Число отклонений от среднего", text: $deviations) }
        case .specification:
            TextField("Нижняя граница допуска", text: $lower)
            TextField("Верхняя граница допуска", text: $upper)
        case .control:
            Picker("Тип данных", selection: $attributeData) {
                Text("Непрерывные измерения").tag(false)
                Text("Число дефектных изделий").tag(true)
            }
            TextField("Размер подгруппы", text: $number)
        case .largeResidual:
            TextField("Модуль стандартизованного остатка больше", text: $number)
        case .unusualPredictors:
            EmptyView()
        }
    }

    private func makeCommand(_ column: Column) -> String? {
        let criterion = switch operation {
        case .date: dateRange
        case .list: invert ? WorksheetConditionalFormat.Criterion.doesNotMatch : .matches
        default: operation.criterion
        }
        var rule = [criterion.rawValue]
        switch operation {
        case .missing: break
        case .greater, .less, .equal, .contains:
            guard let value = literal(lower, as: column.kind) else { return nil }
            rule[0] += " " + value
        case .between, .outside:
            guard let low = literal(lower, as: column.kind), let high = literal(upper, as: column.kind) else { return nil }
            rule[0] += " " + low + " " + high
        case .list:
            if fromColumn {
                guard columns.contains(where: { $0.id == listSource && $0.kind == column.kind }) else { return nil }
                rule[0] += " " + listSource
            } else {
                let rows = list.split(whereSeparator: \.isNewline)
                let values = rows.compactMap { literal(String($0), as: column.kind) }
                guard !values.isEmpty, values.count == rows.count else { return nil }
                rule[0] += " " + values.joined(separator: " ")
            }
        case .date where dateRange != .lastDays: break
        case .date, .highest, .highestPercent, .lowest, .lowestPercent,
             .mostFrequent, .mostFrequentPercent, .leastFrequent, .leastFrequentPercent:
            guard let value = Int(number.trimmingCharacters(in: .whitespaces)), value > 0,
                  value <= operation.maximum else { return nil }
            rule[0] += " \(value)"
        case .outlier:
            if outlierByDeviation {
                guard let value = literal(deviations, as: .numeric), let limit = Double(value), (0...6).contains(limit) else { return nil }
                rule.append("STDEV " + value)
            } else {
                rule.append("BOXPLOT")
            }
        case .specification:
            for (bound, value) in [("LSPEC", lower), ("USPEC", upper)] where !value.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let argument = literal(value, as: column.kind) else { return nil }
                rule.append(bound + " " + argument)
            }
            guard rule.count > 1 else { return nil }
        case .control:
            guard let size = Int32(number.trimmingCharacters(in: .whitespaces)), size > 0 else { return nil }
            rule[0] += " \(attributeData ? 2 : 1) \(size)"
        case .largeResidual:
            guard let value = literal(number, as: .numeric), let limit = Double(value), (0...6).contains(limit) else { return nil }
            rule[0] += " " + value
        case .unusualPredictors: break
        }
        let back: Int?
        let front: Int?
        switch preset {
        case .red: (back, front) = (115, 25)
        case .green: (back, front) = (121, 9)
        case .yellow: (back, front) = (119, 48)
        case .redText: (back, front) = (nil, 25)
        case .custom: (back, front) = (fill < 0 ? nil : fill, textColor < 0 ? nil : textColor)
        }
        var lines = ["CFORMAT " + column.id] + rule
        if let back { lines.append("COLOR \(back)") }
        if let front { lines.append("TCOLOR \(front)") }
        lines.append(preset == .custom && bold ? "BOLD" : "NOBOLD")
        lines.append(preset == .custom && italic ? "ITALIC" : "NOITALIC")
        lines.append(preset == .custom && underline ? "UNDERLINE" : "NOUNDERLINE")
        return lines.joined(separator: ";\n  ") + "."
    }

    private func literal(_ raw: String, as kind: Column.Kind) -> String? {
        guard !raw.trimmingCharacters(in: .whitespaces).isEmpty, !raw.contains(where: \.isNewline) else { return nil }
        if kind != .numeric { return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        guard let number = Double(raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              number.isFinite else { return nil }
        return String(number)
    }

    private func label(_ column: Column) -> String {
        column.name == column.id ? column.id : "\(column.id) · \(column.name)"
    }
}

struct ConditionalFormatColorPicker: View {
    let label: String
    @Binding var selected: Int
    var sessionNumbers = true

    var body: some View {
        Picker(label, selection: $selected) {
            Text("По умолчанию").tag(-1)
            ForEach(options, id: \.self) { number in
                if let index = sessionNumbers ? ConditionalFormatPalette.pickerIndex(for: number) : number,
                   let rgb = ConditionalFormatPalette.rgb(for: index), let color = Self.color(index) {
                    Label {
                        Text(String(format: "#%06X", rgb))
                    } icon: {
                        Image(systemName: "square.fill").foregroundStyle(color)
                    }.tag(number)
                } else {
                    Text("Цвет \(number)").tag(number)
                }
            }
        }
    }

    private var options: [Int] {
        if sessionNumbers { return Array(16...129) }
        let indices = Array(ConditionalFormatPalette.pickerIndices)
        return selected >= 0 && !indices.contains(selected) ? indices + [selected] : indices
    }

    static func color(_ index: Int) -> Color? {
        guard let rgb = ConditionalFormatPalette.rgb(for: index) else { return nil }
        return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }
}
