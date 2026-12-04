import SigmaCore
import SwiftUI

struct WorksheetRecodeDialog: View {
    enum Output: String, CaseIterable, Codable, Hashable, Identifiable {
        case numeric = "В числа"
        case text = "В текст"
        case date = "В дату и время"

        var id: Self { self }
    }

    private enum Method: String, CaseIterable {
        case ranges = "Диапазоны значений"
        case values = "Отдельные значения"
        case single = "Одно значение"
        case count = "Редкие значения по частоте"
        case percent = "Редкие значения по накопленному проценту"
    }

    private enum Destination: String, CaseIterable {
        case original = "В исходные столбцы"
        case append = "В конце текущего листа"
        case specified = "В указанные столбцы"
        case newSheet = "На новом листе"
        case anotherSheet = "В конце другого листа"
    }

    private struct RangeRow: Identifiable {
        let id = UUID()
        var lower = ""
        var upper = ""
        var replacement = ""
    }

    let workspace: Workspace
    let output: Output
    @Environment(\.dismiss) private var dismiss
    @State private var sources = ""
    @State private var method = Method.ranges
    @State private var endpoints = 1
    @State private var rangeRows = [RangeRow()]
    @State private var levels: [Cell] = []
    @State private var replacements: [Cell: String] = [:]
    @State private var current: Cell?
    @State private var replacement = ""
    @State private var frequency = "5"
    @State private var percentage = "80"
    @State private var destination = Destination.append
    @State private var targets: [String: String] = [:]
    @State private var newSheet = ""
    @State private var targetSheet: Int?
    @State private var showSummary = true
    @State private var submitting = false
    @State private var existingSheets = Set<Int>()

    private var columns: [Column] { workspace.activeSheet?.columns.filter { !$0.isHidden } ?? [] }

    private var input: [Column] {
        var ids: [String] = []
        for item in sources.uppercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }) {
            if let range = item.wholeMatch(of: #/C([0-9]+)-C([0-9]+)/#),
               let lower = Int(range.1), let upper = Int(range.2),
               (1...2048).contains(lower), (1...2048).contains(upper) {
                ids += stride(from: lower, through: upper, by: lower <= upper ? 1 : -1).map { "C" + String($0) }
            } else { ids.append(String(item)) }
        }
        let selected = ids.compactMap { id in columns.first { $0.id == id } }
        guard selected.count == ids.count, Set(ids).count == ids.count,
              let first = selected.first, selected.allSatisfy({ $0.kind == first.kind }) else { return [] }
        return selected
    }

    private var methods: [Method] {
        Method.allCases.filter { $0 != .ranges || input.first?.kind != .text }
    }

    var body: some View {
        let selected = input
        let sheets = workspace.project?.workbook.sheets ?? []
        let script = command(input: selected, sheets: sheets)
        VStack(alignment: .leading, spacing: 15) {
            Text(output.rawValue).font(.headline)
            Form {
                HStack {
                    TextField("Исходные столбцы", text: $sources, prompt: Text("C1 C2 или C1-C3"))
                        .accessibilityLabel("Исходные столбцы")
                    Menu("Выбрать") {
                        ForEach(columns) { column in
                            Button(column.id == column.name ? column.id : "\(column.id) · \(column.name)") {
                                let existing = sources.uppercased().split { $0.isWhitespace || $0 == "," }
                                if !existing.contains(Substring(column.id)) {
                                    sources = (existing.map(String.init) + [column.id]).joined(separator: " ")
                                }
                            }
                        }
                    }.disabled(columns.isEmpty)
                }
                if !sources.isEmpty, selected.isEmpty {
                    Text("Укажите разные столбцы одного типа.").foregroundStyle(.secondary)
                }
                Picker("Способ", selection: $method) {
                    ForEach(methods, id: \.self) { Text($0.rawValue).tag($0) }
                }
                rulesSection
                Picker("Сохранить результат", selection: $destination) {
                    ForEach(Destination.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                switch destination {
                case .newSheet:
                    TextField("Имя листа", text: $newSheet, prompt: Text("Автоматически"))
                case .anotherSheet:
                    Picker("Лист", selection: $targetSheet) {
                        Text("Выберите лист").tag(Int?.none)
                        ForEach(sheets.filter { $0.id != workspace.activeSheetID }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                case .specified:
                    ForEach(selected) { column in
                        TextField("Назначение для " + column.id, text: Binding(
                            get: { targets[column.id, default: ""] }, set: { targets[column.id] = $0 }
                        ), prompt: Text("C5 или имя столбца"))
                    }
                case .original, .append:
                    EmptyView()
                }
                Toggle("Показать сводную таблицу", isOn: $showSummary)
            }
            if submitting, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismiss() }
                Button("Перекодировать") {
                    guard let script, workspace.sessionTask == nil else { return }
                    existingSheets = Set(sheets.map(\.id))
                    submitting = true
                    workspace.runSession(script, action: "Перекодировать столбцы")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(script == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 550)
        .onChange(of: input.map(\.id)) {
            if !methods.contains(method) { method = .values }
            replacements = [:]
            refreshLevels()
        }
        .onChange(of: method) { refreshLevels() }
        .onChange(of: workspace.sessionTask == nil) {
            guard submitting, workspace.sessionTask == nil, workspace.sessionIssue == nil else { return }
            if !showSummary {
                let id: Int? = switch destination {
                case .newSheet: workspace.project?.workbook.sheets.first { !existingSheets.contains($0.id) }?.id
                case .anotherSheet: targetSheet
                default: nil
                }
                if let id { workspace.activeSheetID = id; workspace.selection = .sheet(id) }
            }
            dismiss()
        }
    }

    @ViewBuilder private var rulesSection: some View {
        switch method {
        case .ranges:
            Picker("Включать границы", selection: $endpoints) {
                Text("Только нижнюю").tag(1)
                Text("Только верхнюю").tag(2)
                Text("Обе").tag(3)
                Text("Без границ").tag(4)
            }
            HStack {
                Text("Нижняя граница").frame(maxWidth: .infinity, alignment: .leading)
                Text("Верхняя граница").frame(maxWidth: .infinity, alignment: .leading)
                Text("Новое значение").frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: 36, height: 1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ScrollView {
                VStack {
                    ForEach($rangeRows) { $row in
                        HStack {
                            TextField("От", text: $row.lower, prompt: Text("От"))
                            TextField("До", text: $row.upper, prompt: Text("До"))
                            TextField("Новое значение", text: $row.replacement, prompt: Text("Новое значение"))
                            Button(role: .destructive) { rangeRows.removeAll { $0.id == row.id } } label: {
                                Image(systemName: "minus.circle")
                            }.accessibilityLabel("Удалить диапазон").disabled(rangeRows.count == 1)
                        }.labelsHidden()
                    }
                }
            }.frame(height: min(160, CGFloat(rangeRows.count) * 31))
            Button("Добавить диапазон") { rangeRows.append(RangeRow()) }
        case .values:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(levels, id: \.self) { level in
                        HStack {
                            Text(label(level)).frame(maxWidth: .infinity, alignment: .leading)
                            TextField("Новое значение для " + label(level), text: Binding(
                                get: { replacements[level] ?? "" }, set: { replacements[level] = $0 }
                            ), prompt: Text("Новое значение"))
                            Button { replacements.removeValue(forKey: level) } label: { Image(systemName: "arrow.uturn.backward") }
                                .accessibilityLabel("Сбросить значение").disabled(replacements[level] == nil)
                        }
                    }
                }
            }.frame(height: min(190, CGFloat(max(1, levels.count)) * 29))
        case .single:
            Picker("Текущее значение", selection: $current) {
                Text("Выберите значение").tag(Cell?.none)
                ForEach(levels, id: \.self) { Text(label($0)).tag(Optional($0)) }
            }
            TextField("Новое значение", text: $replacement)
        case .count, .percent:
            if method == .count {
                TextField("Частота меньше", text: $frequency)
            } else {
                TextField("Накопленный процент", text: $percentage)
            }
            TextField("Новое значение", text: $replacement)
        }
    }

    private func refreshLevels() {
        levels = []
        current = nil
        guard method == .values || method == .single else { return }
        var distinct = Set<Cell>()
        for column in input {
            distinct.formUnion(column.values.prefix(column.dataRowCount))
        }
        levels = distinct.sorted { left, right in
            if let number = left.number, let other = right.number { return number < other }
            return left.text < right.text
        }
    }

    private func label(_ cell: Cell) -> String {
        if cell == .missing { return "Пропуск" }
        return input.first?.displayText(for: cell) ?? cell.text
    }

    private func command(input: [Column], sheets: [Worksheet]) -> String? {
        guard let first = input.first else { return nil }
        var pairs: [String] = []
        var clauses: [String] = []
        switch method {
        case .ranges:
            guard first.kind != .text else { return nil }
            for row in rangeRows where !row.lower.isEmpty || !row.upper.isEmpty || !row.replacement.isEmpty {
                guard !row.lower.trimmingCharacters(in: .whitespaces).isEmpty,
                      !row.upper.trimmingCharacters(in: .whitespaces).isEmpty,
                      let from = literal(row.lower, kind: first.kind),
                      let to = literal(row.upper, kind: first.kind),
                      let value = resultLiteral(row.replacement),
                      (from == "'*'") == (to == "'*'") else { return nil }
                pairs.append("(" + (from == "'*'" ? from : from + ":" + to) + ") " + value)
            }
            clauses.append("ENDPOINTS \(endpoints)")
        case .values:
            for cell in levels {
                guard let entry = replacements[cell] else { continue }
                guard let key = inputLiteral(cell, column: first), let value = resultLiteral(entry) else { return nil }
                pairs.append("(\(key)) \(value)")
            }
        case .single:
            guard let current, let key = inputLiteral(current, column: first),
                  let value = resultLiteral(replacement) else { return nil }
            pairs = ["(\(key)) \(value)"]
        case .count, .percent:
            guard let cutoff = literal(method == .count ? frequency : percentage, kind: .numeric), cutoff != "'*'",
                  let value = resultLiteral(replacement) else { return nil }
            clauses.append((method == .count ? "LFVALUE " : "LFPERCENT ") + cutoff + " " + value)
        }
        guard !pairs.isEmpty || method == .count || method == .percent else { return nil }
        var main = ["CODE"] + pairs + input.map(\.id)
        switch destination {
        case .original: clauses.append("ORIGINAL")
        case .append: clauses.append("AFTER")
        case .specified:
            for column in input {
                let name = targets[column.id, default: ""].trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, !name.contains(where: \.isNewline) else { return nil }
                main.append(name.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? name.uppercased() : quote(name))
            }
        case .newSheet:
            let name = newSheet.trimmingCharacters(in: .whitespaces)
            guard !name.contains(where: \.isNewline) else { return nil }
            clauses.append(name.isEmpty ? "NEWWS" : "NEWWS " + quote(name))
        case .anotherSheet:
            guard let name = sheets.first(where: { $0.id == targetSheet })?.name,
                  !name.contains(where: \.isNewline) else { return nil }
            clauses.append("AFTER " + quote(name))
        }
        // The form has an explicit output type even when every replacement is missing.
        clauses.append("DTYPE " + (output == .date ? "DATE" : output == .text ? "TEXT" : "NUMERIC"))
        if showSummary { clauses.append("TSUMMARY") }
        return ([main.joined(separator: " ")] + clauses).joined(separator: ";\n  ") + "."
    }

    private func inputLiteral(_ cell: Cell, column: Column) -> String? {
        switch cell {
        case .missing: "'*'"
        case .number(let number): column.kind == .dateSerial ? quote(column.editingText(for: cell)) : String(number)
        case .text(let value): value.contains(where: \.isNewline) ? nil : quote(value)
        }
    }

    private func resultLiteral(_ raw: String) -> String? {
        literal(raw, kind: output == .date ? .dateSerial : output == .text ? .text : .numeric)
    }

    private func literal(_ raw: String, kind: Column.Kind) -> String? {
        guard !raw.contains(where: \.isNewline) else { return nil }
        if kind == .text { return quote(raw) }
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.isEmpty || value == "*" { return "'*'" }
        if kind == .dateSerial { return quote(value) }
        guard let number = Double(value.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        return String(number)
    }

    private func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
