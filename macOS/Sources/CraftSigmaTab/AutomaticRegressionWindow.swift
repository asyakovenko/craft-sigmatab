import SigmaCore
import SwiftUI

struct AutomaticRegressionWindow: View {
    private enum Role: String {
        case excluded = "Не использовать"
        case continuous = "Числовой"
        case categorical = "Категориальный"
    }

    private enum TermSelection: String, CaseIterable {
        case automatic = "Автоматически"
        case stepwise = "Пошаговый отбор"
        case forwardValidation = "Прямой отбор с проверкой"
        case allTerms = "Все члены"

        func command(rows: Int) -> String {
            switch self {
            case .automatic: rows < 1_500 ? "STEPWISE" : "FVALIDATION"
            case .stepwise: "STEPWISE"
            case .forwardValidation: "FVALIDATION"
            case .allTerms: "NONE"
            }
        }
    }

    let workspace: Workspace
    let classification: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var response: String?
    @State private var event: Cell?
    @State private var roles: [String: Role] = [:]
    @State private var validation = CARTRegressionWindow.Validation.automatic
    @State private var termSelection = TermSelection.automatic
    @State private var folds = 5
    @State private var fraction = 0.3
    @State private var bootstrapSeed = 0
    @State private var absolute = false
    @State private var classificationCriterion = "MAXLKH"
    @State private var saveFits = false
    @State private var saveResiduals = false
    @State private var saveProbabilities = false
    @State private var saveSample = false
    @State private var saveModel = false
    @State private var submitted = false

    init(workspace: Workspace, classification: Bool = false) {
        self.workspace = workspace
        self.classification = classification
        _saveModel = State(initialValue: classification)
    }

    private var columns: [Column] {
        workspace.activeSheet?.columns.filter { $0.kind == .numeric || $0.kind == .text } ?? []
    }

    private var responseColumns: [Column] {
        columns.filter { column in
            classification ? BinaryLogistic.levels(in: column).count == 2 : column.kind == .numeric
        }
    }
    private var responseLevels: [Cell] {
        columns.first { $0.id == response }.map(BinaryLogistic.levels(in:)) ?? []
    }
    private var predictors: [Column] { columns.filter { $0.id != response } }
    private var busy: Bool { workspace.sessionTask != nil || workspace.loading }
    private var validationClauses: [String]? {
        if classification && validation == .automatic && termCommand == "FVALIDATION" {
            return ["TEST 0.3", "RANDOMIZE 12345"]
        }
        return validation.clauses(folds: folds, fraction: fraction, column: nil, level: nil)
    }

    private var termCommand: String {
        let rows = columns.first { $0.id == response }?.dataRowCount ?? 0
        if classification && validation == .folds && termSelection == .automatic { return "STEPWISE" }
        return termSelection.command(rows: rows)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Picker("Отклик", selection: $response) {
                    Text("Выберите столбец").tag(nil as String?)
                    ForEach(responseColumns, id: \.id) { column in
                        Text("\(column.id) · \(column.name)").tag(Optional(column.id))
                    }
                }
                if classification {
                    if responseLevels.count == 2 {
                        Picker("Событие", selection: $event) {
                            ForEach(responseLevels, id: \.self) { level in Text(level.text).tag(Optional(level)) }
                        }
                    }
                    if responseColumns.isEmpty {
                        Text("В листе нужен столбец с двумя классами.").foregroundStyle(.secondary)
                    }
                    Picker("Критерий", selection: $classificationCriterion) {
                        Text("Минимум логарифмических потерь").tag("MAXLKH")
                        Text("Максимум ROC AUC").tag("ROC")
                        Text("Минимум доли ошибок").tag("MISCLASS")
                    }
                } else {
                    Picker("Критерий", selection: $absolute) {
                        Text("Максимум R²").tag(false)
                        Text("Минимум MAD").tag(true)
                    }
                }
                Picker("Проверка модели", selection: $validation) {
                    ForEach([CARTRegressionWindow.Validation.automatic, .folds, .holdout], id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                if validation == .folds { TextField("Число блоков", value: $folds, format: .number) }
                if validation == .holdout { TextField("Доля тестовой выборки", value: $fraction, format: .percent) }
                Picker(classification ? "Отбор членов модели" : "Отбор членов линейной модели", selection: $termSelection) {
                    ForEach(TermSelection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("База генератора (0 — из сессии)", value: $bootstrapSeed, format: .number)
                if classification {
                    Toggle("Записать прогноз класса", isOn: $saveFits)
                    Toggle("Записать вероятности классов", isOn: $saveProbabilities)
                    Toggle("Записать разбиение выборки", isOn: $saveSample)
                } else {
                    Toggle("Записать расчётные значения", isOn: $saveFits)
                    Toggle("Записать остатки", isOn: $saveResiduals)
                }
                Toggle(classification ? "Сохранить модель" : "Сохранить модель для прогноза", isOn: $saveModel)
            }
            .disabled(busy)

            Text("Предикторы").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(predictors, id: \.id) { column in
                        Picker("\(column.id) · \(column.name)", selection: Binding(
                            get: { roles[column.id, default: .excluded] },
                            set: { roles[column.id] = $0 }
                        )) {
                            Text(Role.excluded.rawValue).tag(Role.excluded)
                            if column.kind == .numeric { Text(Role.continuous.rawValue).tag(Role.continuous) }
                            Text(Role.categorical.rawValue).tag(Role.categorical)
                        }
                    }
                }
            }
            .frame(height: 150)
            .disabled(busy)

            if submitted, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: run).keyboardShortcut(.defaultAction)
                    .disabled(busy || response == nil || classification && event == nil
                              || validationClauses == nil || !(0..<2_147_483_647).contains(bootstrapSeed)
                              || !predictors.contains { roles[$0.id, default: .excluded] != .excluded })
            }
        }
        .padding(20)
        .frame(width: classification ? 620 : 520)
        .onAppear(perform: reset)
        .onChange(of: response) { if classification { event = responseLevels.last } }
        .onChange(of: termSelection) {
            if classification && termSelection == .forwardValidation && validation == .folds { validation = .holdout }
        }
        .onChange(of: validation) {
            if classification && validation == .folds && termSelection == .forwardValidation { termSelection = .automatic }
        }
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func reset() {
        response = responseColumns.first?.id
        if classification { event = responseLevels.last }
        roles = [:]
        submitted = false
    }

    private func run() {
        guard let response, let validationClauses, (0..<2_147_483_647).contains(bootstrapSeed) else { return }
        var lines = [classification ? "ATCLASS" : "ATREGRESS", "RESPONSE \(response)"]
        if classification {
            guard let event else { return }
            let token = event.number.map { String($0) } ?? "'" + event.text.replacingOccurrences(of: "'", with: "''") + "'"
            lines += ["EVENT " + token, classificationCriterion]
        } else {
            lines.append(absolute ? "LAD" : "LSE")
        }
        lines.append(termCommand)
        if classification {
            let included = predictors.filter { roles[$0.id, default: .excluded] != .excluded }.map(\.id)
            if included.count > 15 { lines.append("TERMS " + included.joined(separator: " ")) }
        }
        for (role, keyword) in [(Role.continuous, "CONTINUOUS"), (.categorical, "CATEGORICAL")] {
            let ids = predictors.filter { roles[$0.id] == role }.map(\.id)
            if !ids.isEmpty { lines.append(keyword + " " + ids.joined(separator: " ")) }
        }
        if bootstrapSeed > 0 { lines.append("BRANDOMIZE \(bootstrapSeed)") }
        if saveModel { lines.append("SMODEL") }
        var names = Set(workspace.activeSheet?.columns.map { $0.name.lowercased() } ?? [])
        func output(_ base: String) -> String {
            var name = base
            var suffix = 1
            while !names.insert(name.lowercased()).inserted {
                name = "\(base)_\(suffix)"
                suffix += 1
            }
            return "'\(name)'"
        }
        if classification {
            if saveSample { lines.append("SSAMPLE " + output("Разбиение выборки")) }
            if saveFits { lines.append("SPCLASS " + output("Прогноз класса")) }
            if saveProbabilities {
                lines.append("SEPROB " + output("Вероятность события") + " " + output("Вероятность несобытия"))
            }
        } else {
            if saveFits { lines.append("SFIT " + output("Fit")) }
            if saveResiduals { lines.append("SRESID " + output("Resi")) }
        }
        workspace.paneMode = .dataAndOutput
        submitted = true
        workspace.runSession((lines + validationClauses).joined(separator: ";\n  ") + ".",
                             action: classification ? AutomaticClassification.title : AutomaticRegression.title)
    }
}
