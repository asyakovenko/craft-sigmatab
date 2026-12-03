import SigmaCore
import SwiftUI

struct OptimalMixtureDesignDialog: View {
    enum Family {
        case mixture, factorial, surface

        var title: String {
            switch self {
            case .mixture: OptimalMixtureDesign.title
            case .factorial: OptimalFactorialDesign.title
            case .surface: OptimalFactorialDesign.surfaceTitle
            }
        }
    }

    private enum Task: String, CaseIterable, Identifiable {
        case select = "Выбрать опыты"
        case augment = "Дополнить или улучшить план"
        case evaluate = "Оценить заданный план"
        var id: Self { self }
    }

    @Bindable var workspace: Workspace
    var family: Family = .mixture
    @Environment(\.dismiss) private var dismiss
    @State private var useDistance = false
    @State private var task = Task.select
    @State private var runs = "10"
    @State private var order = MixtureRegression.Order.quadratic
    @State private var modelOrder = 2
    @State private var distanceFactors: Set<String> = []
    @State private var customTerms = false
    @State private var terms = ""
    @State private var pseudo = false
    @State private var includeProcess = true
    @State private var includeAmount = true
    @State private var includeBlocks = false
    @State private var initial = ""
    @State private var showMethods = false
    @State private var random = false
    @State private var percent = "50"
    @State private var trials = "1"
    @State private var seed = ""
    @State private var improvement = 1
    @State private var exchange = 1
    @State private var brief = 2
    @State private var showStorage = false
    @State private var storeSelection = true
    @State private var storeSheet = true
    @State private var output = ""
    @State private var copies: Set<String> = []
    @State private var submitted = false
    @State private var issue: String?

    private var sheet: Worksheet? { workspace.activeSheet }
    private var layout: MixtureDesign.Layout? { sheet?.mixturePlan }
    private var factorLayout: FactorialAnalysis.Layout? {
        switch family {
        case .mixture: nil
        case .factorial: sheet?.factorialLayout.flatMap { $0.isGeneralFull == true ? $0 : nil }
        case .surface: sheet.flatMap { ResponseSurfaceAnalysis.designColumns(for: $0, screening: false) }
        }
    }
    private var factors: [String] { family == .mixture ? layout?.components ?? [] : factorLayout?.factors ?? [] }
    private var designBlock: String? { family == .mixture ? layout?.block : factorLayout?.block }
    private var distanceCandidates: [Column] {
        sheet?.columns.filter { $0.kind == .numeric && factors.contains($0.id) } ?? []
    }
    private var otherColumns: [Column] {
        let roles = family == .mixture
            ? (layout?.process ?? []) + [layout?.amount, layout?.standardOrder, layout?.runOrder, layout?.block, layout?.pointType].compactMap { $0 }
            : [factorLayout?.standardOrder, factorLayout?.runOrder, factorLayout?.block, factorLayout?.center].compactMap { $0 }
        let reserved = Set(factors + roles)
        return sheet?.columns.filter { !reserved.contains($0.id) } ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if factors.isEmpty {
                ContentUnavailableView("На текущем листе нет подходящего плана", systemImage: "tablecells")
            } else {
                Form {
                    if family != .factorial {
                        Picker("Критерий", selection: $useDistance) {
                            Text("D-оптимальность").tag(false)
                            Text("Расстояние").tag(true)
                        }.accessibilityLabel("Критерий")
                    }
                    Picker("Задача", selection: $task) {
                        ForEach(Task.allCases.filter { !useDistance || $0 != .evaluate }) { value in
                            Text(value.rawValue).tag(value)
                        }
                    }.accessibilityLabel("Задача")
                    if task != .evaluate {
                        TextField("Число опытов", text: $runs).accessibilityLabel("Число опытов")
                    }
                    if task != .select {
                        Picker("Исходный индикатор", selection: $initial) {
                            if task == .evaluate || !useDistance { Text("Все опыты").tag("") }
                            else { Text("Выберите столбец").tag("") }
                            ForEach(otherColumns.filter { $0.kind == .numeric }) { column in Text(column.name).tag(column.id) }
                        }
                    }
                    if !useDistance { modelOptions }
                    if useDistance && family == .surface {
                        Section("Столбцы для расчёта расстояния") {
                            ForEach(distanceCandidates) { column in
                                Toggle(column.name, isOn: Binding(get: { distanceFactors.contains(column.id) }, set: { selected in
                                    if selected { distanceFactors.insert(column.id) }
                                    else { distanceFactors.remove(column.id) }
                                }))
                            }
                        }
                    }
                    if family == .mixture && layout?.process.isEmpty == false {
                        Toggle("Учесть процессные переменные", isOn: $includeProcess)
                    }
                    if family == .mixture && layout?.amount != nil { Toggle("Учесть количество смеси", isOn: $includeAmount) }
                    if !useDistance {
                        let blocks = sheet?.columns.first { $0.id == designBlock }
                        if let blocks, Set(blocks.values.filter { $0 != .missing }).count > 1 {
                            Toggle("Учесть блоки", isOn: $includeBlocks)
                        }
                    }
                    if task != .evaluate && !useDistance { methods }
                    if task != .evaluate { storage }
                    Picker("Отчёт", selection: $brief) {
                        Text("Только сохранить результаты").tag(0)
                        Text("Итоговый план").tag(1)
                        Text("Исходный и итоговый планы").tag(2)
                        Text("Итоговый план и матрица").tag(3)
                    }
                }.formStyle(.grouped)
            }
            if let error = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить", action: run).keyboardShortcut(.defaultAction)
                    .disabled(factors.isEmpty || workspace.loading || workspace.sessionTask != nil ||
                              (useDistance && task == .augment && initial.isEmpty))
            }
        }
        .padding(18)
        .frame(width: 565, height: 620)
        .onChange(of: useDistance) { _, useDistance in
            if useDistance && task == .evaluate { task = .select }
        }
        .onChange(of: workspace.sessionTask == nil) { _, done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
        .onAppear {
            let count = sheet?.rowCount ?? 0
            runs = String(min(count, max(family == .surface ? 20 : 10, factors.count + 1)))
            terms = factors.joined(separator: " ")
            distanceFactors = Set(distanceCandidates.map(\.id))
            if family != .mixture, let blocks = sheet?.columns.first(where: { $0.id == designBlock }) {
                includeBlocks = Set(blocks.values.filter { $0 != .missing }).count > 1
            }
        }
    }

    private var modelOptions: some View {
        Section("Члены модели") {
            Toggle("Указать члены модели вручную", isOn: $customTerms)
            if customTerms {
                TextField("Члены модели", text: $terms, prompt: Text("C5 C6 C7 C5*C6"))
            } else if family == .mixture {
                Picker("Порядок модели", selection: $order) {
                    ForEach(MixtureRegression.Order.allCases, id: \.rawValue) { degree in
                        Text(degree.title).tag(degree)
                    }
                }
            } else {
                Picker("Порядок модели", selection: $modelOrder) {
                    Text("Линейные члены").tag(1)
                    Text(family == .surface ? "Полная квадратичная модель" : "Линейные и парные взаимодействия").tag(2)
                    if family == .surface {
                        Text("Линейные члены и квадраты").tag(3)
                        Text("Линейные и парные взаимодействия").tag(4)
                    }
                }
            }
            if family == .mixture { Toggle("Псевдокомпоненты", isOn: $pseudo) }
        }
    }

    private var methods: some View {
        Section {
            Toggle("Методы выбора", isOn: $showMethods).toggleStyle(.checkbox)
            if showMethods {
                if task == .select {
                    Toggle("Часть опытов выбрать случайно", isOn: $random)
                    if random {
                        TextField("Случайных опытов, %", text: $percent)
                        TextField("Число стартовых планов", text: $trials)
                        TextField("Начальное число (необязательно)", text: $seed)
                    }
                }
                Picker("Улучшение", selection: $improvement) {
                    Text("Обмен опытов").tag(1)
                    Text("Метод Фёдорова").tag(2)
                    Text("Без улучшения").tag(0)
                }
                if improvement == 1 { Stepper("За один обмен: \(exchange)", value: $exchange, in: 1...5) }
            }
        }
    }

    private var storage: some View {
        Section {
            Toggle("Сохранение плана", isOn: $showStorage).toggleStyle(.checkbox)
            if showStorage {
                Toggle("Записать индикатор выбранных опытов", isOn: $storeSelection)
                if storeSelection { TextField("Столбец индикатора", text: $output, prompt: Text("OptPoint")) }
                Toggle("Скопировать опыты на отдельный лист", isOn: $storeSheet)
                if storeSheet {
                    ForEach(otherColumns) { column in
                        Toggle("Копировать " + column.name, isOn: Binding(
                            get: { copies.contains(column.id) },
                            set: { enabled in
                                if enabled { copies.insert(column.id) } else { copies.remove(column.id) }
                            }
                        ))
                    }
                }
            }
        }
    }

    private func run() {
        guard workspace.commitEditing(), let sheet, !factors.isEmpty else { return }
        do {
            guard task == .evaluate || runs.trimmingCharacters(in: .whitespaces).allSatisfy(\.isNumber),
                  let count = task == .evaluate ? 0 : Int(runs.trimmingCharacters(in: .whitespaces)),
                  count >= 0 else { throw SigmaError.invalid("Укажите целое число опытов.") }
            let processes = family == .mixture && includeProcess ? layout?.process ?? [] : []
            let amount = family == .mixture && includeAmount ? layout?.amount : nil
            var lines = ["OPTDES \(count)"]
            if useDistance {
                let columns = family == .mixture ? factors + processes + [amount].compactMap { $0 }
                    : factors.filter(distanceFactors.contains)
                guard columns.count >= 2 else { throw SigmaError.invalid("Укажите не менее двух столбцов для расчёта расстояния.") }
                lines[0] += " " + columns.joined(separator: " ")
            } else {
                let model: String
                if customTerms {
                    model = terms.trimmingCharacters(in: .whitespacesAndNewlines)
                } else if family == .mixture {
                    model = order.rawValue
                } else {
                    let paired = modelOrder == 2 || modelOrder == 4
                    var selected = try FactorialAnalysis.factorialTerms(factors, through: paired ? 2 : 1)
                    if family == .surface, modelOrder == 2 || modelOrder == 3 {
                        let categorical = sheet.responseSurfacePlan?.categorical ?? []
                        let squares = sheet.columns.filter { factors.contains($0.id) && $0.kind == .numeric && !categorical.contains($0.id) }
                        selected += squares.map { RegressionTerm([$0.id, $0.id]) }
                    }
                    model = selected.map { $0.predictorIDs.joined(separator: "*") }.joined(separator: " ")
                }
                guard !model.isEmpty, model.allSatisfy({ $0.isLetter || $0.isNumber || " *-".contains($0) })
                else { throw SigmaError.invalid("Укажите идентификаторы столбцов и взаимодействия через звёздочку.") }
                let command = family == .mixture ? "MIXMODEL" : family == .surface ? "RESMODEL" : "FACMODEL"
                lines.append(command + " " + model)
                if family == .mixture && pseudo { lines.append("PSEUDO") }
                if includeBlocks, let designBlock { lines.append("BLOCK " + designBlock) }
            }
            if !processes.isEmpty { lines.append("PROCESS " + processes.joined(separator: " ")) }
            if let amount { lines.append("AMOUNT " + amount) }
            if task != .select {
                lines.append((task == .evaluate ? "EVALUATE" : "AUGMENT") + (initial.isEmpty ? "" : " " + initial))
            }
            if !useDistance, task != .evaluate {
                if random && task == .select {
                    guard let p = Int(percent), (1...100).contains(p), let n = Int(trials), (1...25).contains(n)
                    else { throw SigmaError.invalid("Введите долю случайных опытов от 1 до 100 и число планов от 1 до 25.") }
                    var command = "GENERATE \(p) \(n)"
                    if !seed.isEmpty {
                        guard let value = Double(seed), value.isFinite, value > 0 else {
                            throw SigmaError.invalid("Начальное число должно быть положительным.")
                        }
                        command += " \(value)"
                    }
                    lines.append(command)
                }
                lines.append(improvement == 2 ? "FEDOROV" : (improvement == 1 ? "EXCHANGE \(exchange)" : "NOEXCHANGE"))
            }
            if task != .evaluate {
                if storeSelection {
                    let supplied = output.trimmingCharacters(in: .whitespacesAndNewlines)
                    if supplied.isEmpty {
                        var name = "OptPoint", suffix = 1
                        while sheet.columns.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                            suffix += 1
                            name = "OptPoint\(suffix)"
                        }
                        lines.append("INDICATOR '\(name)'")
                    } else {
                        guard supplied.allSatisfy({ $0.isLetter || $0.isNumber || " _".contains($0) }) else {
                            throw SigmaError.invalid("Укажите имя или идентификатор столбца индикатора.")
                        }
                        let id = sheet.columns.first { $0.id.caseInsensitiveCompare(supplied) == .orderedSame }?.id
                        let target = id ?? (supplied.uppercased().hasPrefix("C") && Int(supplied.dropFirst()) != nil
                                            ? supplied : "'\(supplied)'")
                        lines.append("INDICATOR " + target)
                    }
                }
                if storeSheet {
                    lines.append("DESIGN")
                    let copied = otherColumns.map(\.id).filter(copies.contains)
                    if !copied.isEmpty { lines.append("COPY " + copied.joined(separator: " ")) }
                }
            }
            lines.append("BRIEF \(brief)")
            issue = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: family.title)
        } catch {
            issue = error.localizedDescription
        }
    }
}
