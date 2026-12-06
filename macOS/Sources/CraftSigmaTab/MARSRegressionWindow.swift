import SigmaCore
import SwiftUI

struct MARSRegressionWindow: View {
    private enum Role: String, CaseIterable {
        case excluded = "Не использовать"
        case continuous = "Числовой"
        case linear = "Числовой · только линейный эффект"
        case categorical = "Категориальный"

        var isContinuous: Bool { self == .continuous || self == .linear }
    }

    private enum Validation: String, CaseIterable {
        case automatic = "Автоматически"
        case none = "Без проверки"
        case holdout = "Отдельная тестовая выборка"
        case randomFolds = "Кросс-валидация по случайным блокам"
        case columnFolds = "Кросс-валидация по столбцу"
    }

    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response: String?
    @State private var weights: String?
    @State private var roles: [String: Role] = [:]
    @State private var terms = 30
    @State private var minimum = 0
    @State private var interactionOrder = 1
    @State private var interactionColumns: Set<String> = []
    @State private var validation = Validation.automatic
    @State private var foldCount = 5
    @State private var foldColumn: String?
    @State private var saveSample = false
    @State private var testFraction = 0.3
    @State private var useMAD = false
    @State private var importancePercent = 100.0
    @State private var percentResiduals = false
    @State private var showMethod = true
    @State private var showResponse = true
    @State private var showSummary = true
    @State private var showEquation = true
    @State private var showLargestResiduals = false
    @State private var largestResidualPercent = 20.0
    @State private var saveModel = true
    @State private var saveFits = false
    @State private var saveResiduals = false
    @State private var submitted = false

    private var columns: [Column] {
        workspace.activeSheet?.columns.filter { $0.kind != .dateSerial } ?? []
    }

    private var predictors: [Column] { columns.filter { $0.id != response && $0.id != weights } }
    private var selected: [Column] { predictors.filter { roles[$0.id, default: .excluded] != .excluded } }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private var selectedInteractions: [String] { selected.map(\.id).filter(interactionColumns.contains) }

    var body: some View {
        Form {
            Picker("Отклик", selection: $response) {
                Text("Выберите столбец").tag(String?.none)
                ForEach(numeric) { Text($0.name).tag(Optional($0.id)) }
            }
            Picker("Веса", selection: $weights) {
                Text("Без весов").tag(String?.none)
                ForEach(numeric.filter { $0.id != response }) { Text($0.name).tag(Optional($0.id)) }
            }
            Section("Предикторы") {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(predictors) { column in
                            Picker(column.name, selection: Binding(
                                get: { roles[column.id, default: .excluded] },
                                set: { roles[column.id] = $0 }
                            )) {
                                ForEach(Role.allCases.filter { !$0.isContinuous || column.kind == .numeric }, id: \.self) {
                                    Text($0.rawValue).tag($0)
                                }
                            }
                        }
                    }
                }
                .frame(minHeight: 85, maxHeight: 180)
            }
            TextField("Максимум базисных функций", value: $terms, format: .number)
            TextField("Минимум наблюдений между узлами (0 — автоматически)", value: $minimum, format: .number)
            Picker("Взаимодействия", selection: $interactionOrder) {
                Text("Без взаимодействий").tag(1)
                ForEach(2...4, id: \.self) { Text("До порядка \($0)").tag($0) }
            }
            if interactionOrder > 1 && !selected.isEmpty {
                Menu(selectedInteractions.isEmpty ? "Предикторы для взаимодействий · Все" : "Предикторы для взаимодействий · \(selectedInteractions.count)") {
                    Button("Все предикторы") { interactionColumns.removeAll() }
                    ForEach(selected) { column in
                        Toggle(column.name, isOn: Binding(
                            get: { interactionColumns.contains(column.id) },
                            set: { enabled in
                                if enabled { interactionColumns.insert(column.id) }
                                else { interactionColumns.remove(column.id) }
                            }
                        ))
                    }
                }
            }
            Picker("Проверка модели", selection: $validation) {
                ForEach(Validation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if validation == .holdout {
                TextField("Доля тестовой выборки", value: $testFraction, format: .number)
            }
            if validation == .randomFolds {
                TextField("Число блоков", value: $foldCount, format: .number)
            }
            if validation == .columnFolds {
                Picker("Столбец блоков", selection: $foldColumn) {
                    Text("Выберите столбец").tag(String?.none)
                    ForEach(columns) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if validation == .automatic || validation == .holdout || validation == .randomFolds {
                Toggle("Записать разбиение", isOn: $saveSample)
            }
            Toggle("Выбирать модель по минимуму MAD", isOn: $useMAD)
            TextField("Важность предикторов, % (0 — все)", value: $importancePercent, format: .number)
            Toggle("Показывать остатки в процентах", isOn: $percentResiduals)
            DisclosureGroup("Таблицы отчёта") {
                Toggle("Метод", isOn: $showMethod)
                Toggle("Сведения об отклике", isOn: $showResponse)
                Toggle("Сводка модели", isOn: $showSummary)
                Toggle("Уравнение регрессии", isOn: $showEquation)
                Toggle("Доля ошибки от крупнейших остатков", isOn: $showLargestResiduals)
                if showLargestResiduals {
                    TextField("Крупнейшие остатки, %", value: $largestResidualPercent, format: .number)
                }
            }
            Toggle("Сохранить модель для прогноза", isOn: $saveModel)
            Toggle("Записать расчётные значения", isOn: $saveFits)
            Toggle("Записать остатки", isOn: $saveResiduals)
            if submitted, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(response == nil || selected.isEmpty || !(1...200).contains(terms) || minimum < 0
                              || !(0...100).contains(importancePercent)
                              || (showLargestResiduals && !(largestResidualPercent > 0 && largestResidualPercent <= 100))
                              || (validation == .holdout && !(testFraction > 0 && testFraction < 1))
                              || (validation == .randomFolds && !(2...100).contains(foldCount))
                              || (interactionOrder > 1 && !selectedInteractions.isEmpty && selectedInteractions.count < interactionOrder)
                              || (validation == .columnFolds && foldColumn == nil) || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 510)
        .onChange(of: workspace.activeSheetID, initial: true) { _, _ in
            response = numeric.first?.id
            weights = nil
            foldColumn = nil
            roles.removeAll()
            interactionColumns.removeAll()
        }
        .onChange(of: response) { _, value in
            if weights == value { weights = nil }
        }
        .onChange(of: workspace.sessionTask == nil) { _, idle in
            if idle && submitted && workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func submit() {
        guard let response, let responseColumn = columns.first(where: { $0.id == response }) else { return }
        var lines = ["MARS", "RESPONSE \(response)", "BFUNCTIONS \(terms)", "MINOBS \(minimum)"]
        let predictorLists = [
            ("CONTINUOUS", selected.filter { roles[$0.id]?.isContinuous == true }),
            ("CATEGORICAL", selected.filter { roles[$0.id] == .categorical }),
            ("NTRANSFORM", selected.filter { roles[$0.id] == .linear })
        ]
        for (command, columns) in predictorLists where !columns.isEmpty {
            lines.append(command + " " + columns.map(\.id).joined(separator: " "))
        }
        if let weights { lines.append("WEIGHT \(weights)") }
        if interactionOrder > 1 {
            lines.append((["SINTERACT", String(interactionOrder)] + selectedInteractions).joined(separator: " "))
        }
        switch validation {
        case .automatic:
            let weightColumn = columns.first { $0.id == weights }
            let method = MARSRegression.defaultValidation(response: responseColumn, weights: weightColumn, inDialog: true)
            if case .foldsRandom(let count, _) = method {
                lines.append("CVTEST \(count)")
            } else if case .testRandom(let fraction, _) = method {
                lines.append("TEST \(fraction)")
            }
        case .none: lines.append("NTEST")
        case .holdout: lines.append("TEST \(testFraction)")
        case .randomFolds: lines.append("CVTEST \(foldCount)")
        case .columnFolds:
            guard let foldColumn else { return }
            lines.append("CVTEST \(foldColumn)")
        }
        if saveSample && (validation == .automatic || validation == .holdout || validation == .randomFolds) {
            lines.append("SSAMPLE 'Sample_Id'")
        }
        if useMAD { lines.append("MAD") }
        let reportTables = [(showMethod, "TMETHOD"), (showResponse, "TRESPONSE"),
                            (showSummary, "TSUMMARY"), (showEquation, "TEQUATION")]
        let usesDefaultTables = reportTables.allSatisfy { $0.0 }
        if !usesDefaultTables {
            lines += ["NODEFAULT", "GRSQ", "GFIT", "GRBOX", "GPLOT2D"]
            lines += reportTables.filter { $0.0 }.map { $0.1 }
        }
        if !usesDefaultTables || importancePercent != 100 { lines.append("GIMPORTANCE \(importancePercent)") }
        if percentResiduals {
            if usesDefaultTables { lines.append("GRBOX") }
            lines.append("RTYPE 2")
        }
        if showLargestResiduals { lines.append("TPERROR \(largestResidualPercent)") }
        if saveModel { lines.append("SMARS") }
        if saveFits { lines.append("SFIT 'Расчёт MARS'") }
        if saveResiduals { lines.append("SRESID 'Остатки MARS'") }
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n  ") + ".", action: MARSRegression.title)
    }
}
