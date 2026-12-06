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
    @Environment(\.dismiss) private var dismiss
    @State private var response: String?
    @State private var roles: [String: Role] = [:]
    @State private var validation = CARTRegressionWindow.Validation.automatic
    @State private var termSelection = TermSelection.automatic
    @State private var folds = 5
    @State private var fraction = 0.3
    @State private var bootstrapSeed = 0
    @State private var absolute = false
    @State private var saveFits = false
    @State private var saveResiduals = false
    @State private var saveModel = false
    @State private var submitted = false

    private var columns: [Column] {
        workspace.activeSheet?.columns.filter { $0.kind == .numeric || $0.kind == .text } ?? []
    }

    private var predictors: [Column] { columns.filter { $0.id != response } }
    private var busy: Bool { workspace.sessionTask != nil || workspace.loading }
    private var validationClauses: [String]? {
        validation.clauses(folds: folds, fraction: fraction, column: nil, level: nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Picker("Отклик", selection: $response) {
                    Text("Выберите столбец").tag(nil as String?)
                    ForEach(columns.filter { $0.kind == .numeric }, id: \.id) { column in
                        Text("\(column.id) · \(column.name)").tag(Optional(column.id))
                    }
                }
                Picker("Критерий", selection: $absolute) {
                    Text("Максимум R²").tag(false)
                    Text("Минимум MAD").tag(true)
                }
                Picker("Проверка модели", selection: $validation) {
                    ForEach([CARTRegressionWindow.Validation.automatic, .folds, .holdout], id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                if validation == .folds { TextField("Число блоков", value: $folds, format: .number) }
                if validation == .holdout { TextField("Доля тестовой выборки", value: $fraction, format: .percent) }
                Picker("Отбор членов линейной модели", selection: $termSelection) {
                    ForEach(TermSelection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("База генератора (0 — из сессии)", value: $bootstrapSeed, format: .number)
                Toggle("Записать расчётные значения", isOn: $saveFits)
                Toggle("Записать остатки", isOn: $saveResiduals)
                Toggle("Сохранить модель для прогноза", isOn: $saveModel)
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
                    .disabled(busy || response == nil || validationClauses == nil || !(0..<2_147_483_647).contains(bootstrapSeed)
                              || !predictors.contains { roles[$0.id, default: .excluded] != .excluded })
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear(perform: reset)
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func reset() {
        response = columns.first { $0.kind == .numeric }?.id
        roles = [:]
        submitted = false
    }

    private func run() {
        guard let response, let validationClauses, (0..<2_147_483_647).contains(bootstrapSeed) else { return }
        var lines = ["ATREGRESS", "RESPONSE \(response)", absolute ? "LAD" : "LSE"]
        let responseRows = columns.first { $0.id == response }?.dataRowCount ?? 0
        lines.append(termSelection.command(rows: responseRows))
        for (role, keyword) in [(Role.continuous, "CONTINUOUS"), (.categorical, "CATEGORICAL")] {
            let ids = predictors.filter { roles[$0.id] == role }.map(\.id)
            if !ids.isEmpty { lines.append(keyword + " " + ids.joined(separator: " ")) }
        }
        if bootstrapSeed > 0 { lines.append("BRANDOMIZE \(bootstrapSeed)") }
        if saveModel { lines.append("SMODEL") }
        let names = Set(workspace.activeSheet?.columns.map { $0.name.lowercased() } ?? [])
        for (enabled, keyword, base) in [(saveFits, "SFIT", "Fit"), (saveResiduals, "SRESID", "Resi")] where enabled {
            var name = base
            var suffix = 1
            while names.contains(name.lowercased()) {
                name = "\(base)_\(suffix)"
                suffix += 1
            }
            lines.append("\(keyword) '\(name)'")
        }
        workspace.paneMode = .dataAndOutput
        submitted = true
        workspace.runSession((lines + validationClauses).joined(separator: ";\n  ") + ".", action: AutomaticRegression.title)
    }
}
