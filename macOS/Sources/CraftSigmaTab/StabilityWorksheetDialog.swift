import SigmaCore
import SwiftUI

struct StabilityWorksheetDialog: View {
    static let title = "Создать лист исследования стабильности"
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var schedule = "0 3 6 9 12 18 24 36 48"
    @State private var dates = ""
    @State private var start = "0"
    @State private var interval = "12"
    @State private var dateUnit = 1
    @State private var startDate = Date()
    @State private var timeCount = 9
    @State private var batches = 3
    @State private var repeats = 1
    @State private var names = ""
    @State private var inputColumns = ""
    @State private var unit = "Month"
    @State private var order = 3
    @State private var seed = ""
    @State private var standard = false
    @State private var issue: String?
    @State private var submitted = false

    var body: some View {
        Form {
            Picker("Сроки испытаний", selection: $mode) {
                ForEach(Array(["Числа с разными интервалами", "Числа с постоянным интервалом",
                               "Даты с разными интервалами", "Даты с постоянным интервалом",
                               "Столбец сроков для каждой партии"].enumerated()), id: \.offset) { i, name in Text(name).tag(i) }
            }
            if mode == 4 {
                TextField("Столбцы сроков по партиям", text: $inputColumns, prompt: Text("C1 C2 C3"))
            } else {
                Stepper("Количество сроков: \(timeCount)", value: $timeCount, in: 3...100)
                if mode == 0 { TextField("Сроки испытаний", text: $schedule) }
                if mode == 2 {
                    DatePicker("Начальная дата", selection: $startDate, displayedComponents: .date)
                    TextField("Даты (ГГГГ-ММ-ДД)", text: $dates)
                }
                if mode == 1 || mode == 3 {
                    if mode == 1 { TextField("Начальный срок", text: $start) }
                    else {
                        DatePicker("Начальная дата", selection: $startDate, displayedComponents: .date)
                        Picker("Интервал в", selection: $dateUnit) {
                            Text("Днях").tag(0); Text("Месяцах").tag(1); Text("Годах").tag(2)
                        }
                    }
                    TextField("Длина интервала", text: $interval)
                }
                TextField("Название столбца сроков", text: $unit)
                Stepper("Количество партий: \(batches)", value: $batches, in: 1...100)
                TextField("Названия партий через запятую", text: $names, prompt: Text("1, 2, 3"))
            }
            Stepper("Образцов из каждой партии на срок: \(repeats)", value: $repeats, in: 1...50)
            DisclosureGroup("Параметры") {
                Picker("Порядок испытаний", selection: $order) {
                    Text("Стандартный").tag(0)
                    Text("По партиям, повторы вместе").tag(1)
                    Text("Случайный по партиям, повторы вместе").tag(2)
                    Text("Случайный по партиям и повторам").tag(3)
                }
                if order >= 2 { TextField("Начальное значение генератора", text: $seed) }
                Toggle("Сохранить стандартный порядок", isOn: $standard)
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Создать", action: run).keyboardShortcut(.defaultAction).disabled(workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 510)
        .onChange(of: mode) { _, selection in
            if selection == 2 && dates.isEmpty { fillDates() }
            if selection == 2 || selection == 3 { unit = "Date" }
            else if selection < 2 && unit == "Date" { unit = "Month" }
        }
        .onChange(of: startDate) { _, _ in if mode == 2 { fillDates() } }
        .onChange(of: timeCount) { _, count in
            if mode == 2 { fillDates() }
            if mode == 0 {
                var items = schedule.split(whereSeparator: \.isWhitespace).prefix(count).map(String.init)
                while items.count < count {
                    if items.isEmpty { items.append("0"); continue }
                    guard let last = Double(items.last!) else { break }
                    let next = last + (items.count < 5 ? 3 : items.count < 7 ? 6 : 12)
                    items.append(next.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never)))
                }
                schedule = items.joined(separator: " ")
            }
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func fillDates() {
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.dateFormat = "yyyy-MM-dd"
        var day = startDate, entries = [formatter.string(from: startDate)]
        for i in 1..<timeCount {
            guard let next = calendar.date(byAdding: .month, value: i < 5 ? 3 : i < 7 ? 6 : 12, to: day) else { return }
            day = next
            entries.append(formatter.string(from: day))
        }
        dates = entries.joined(separator: " ")
    }

    private func run() {
        func tokens(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
        func safe(_ value: String) -> Bool { !value.isEmpty && !value.contains { $0.isNewline || "';#\"".contains($0) } }
        let different = mode == 4
        var command: [String]
        let batchNames = names.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        issue = "Проверьте сроки, имена и параметры испытаний."
        if different {
            let cols = tokens(inputColumns)
            guard !cols.isEmpty, cols.allSatisfy({ id in workspace.activeSheet?.columns.contains(where: { $0.id == id.uppercased() }) == true }) else { return }
            command = ["SSWORKSHEET \(cols.count) \(repeats)", "TIME " + cols.joined(separator: " ")]
        } else {
            let times: [String]
            switch mode {
            case 0:
                times = tokens(schedule)
                guard times.allSatisfy({ Double($0)?.isFinite == true }) else { return }
            case 1:
                guard let first = Double(start), let delta = Double(interval), delta > 0 else { return }
                times = (0..<timeCount).map { String(first + Double($0) * delta) }
            case 2:
                let parts = tokens(dates)
                guard parts.allSatisfy(safe) else { return }
                times = parts.map { "'\($0)'" }
            default:
                guard let step = Int(interval), (1...1_000_000).contains(step) else { return }
                let calendar = Calendar(identifier: .gregorian)
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_US_POSIX")
                fmt.calendar = calendar
                fmt.dateFormat = "yyyy-MM-dd"
                var day = startDate, entries = [String]()
                for i in 0..<timeCount {
                    if i > 0 {
                        guard let next = calendar.date(byAdding: [.day, .month, .year][dateUnit], value: step, to: day) else { return }
                        day = next
                    }
                    entries.append("'\(fmt.string(from: day))'")
                }
                times = entries
            }
            guard times.count == timeCount, safe(unit), !["RunOrder","StdOrder","Batch","Response"].contains(where: { $0.caseInsensitiveCompare(unit) == .orderedSame }) else { return }
            command = ["SSWORKSHEET \(times.count) \(batches) \(repeats)", "TIME " + times.joined(separator: " ")]
            if !names.isEmpty {
                guard batchNames.count == batches, batchNames.allSatisfy(safe) else { return }
                command.append("BNAME " + batchNames.map { "'\($0)'" }.joined(separator: " "))
            }
        }
        if order > 0 {
            var option = ["", "NRANDOMIZE", "BRANDOMIZE", "RANDOMIZE"][order]
            if order >= 2 && !seed.isEmpty {
                guard let n = Int(seed), n > 0 else { return }
                option += " \(n)"
            }
            command.append(option)
        }
        if standard { command.append(different ? "SORDER" : "SORDER 'StdOrder'") }
        command += different ? ["RORDER","XMATRIX","SRESPONSE"] : ["RORDER 'RunOrder'","XMATRIX '\(unit)' 'Batch'","SRESPONSE 'Response'"]
        command.append("TSUMMARY")
        issue = nil
        submitted = true
        workspace.runSession(command.joined(separator: ";\n") + ".", action: Self.title, newSheet: different ? nil : "Исследование стабильности")
    }
}
