import SigmaCore
import SwiftUI

// Keep the original report titles in SigmaCore for saved projects.
extension TreeNetClassification {
    static let menuTitle = "Классификация TreeNet"
    static let predictorMenuTitle = menuTitle + " · Отбор предикторов"
}

extension TreeNetRegression {
    static let menuTitle = "Регрессия TreeNet"
    static let predictorMenuTitle = menuTitle + " · Отбор предикторов"
}

extension RandomForestClassification {
    static let menuTitle = "Классификация методом случайного леса"
}

extension RandomForestRegression {
    static let menuTitle = "Регрессия методом случайного леса"
}

struct TreeNetRegressionWindow: View {
    private enum Role: String, CaseIterable {
        case excluded = "Не использовать"
        case continuous = "Числовой"
        case categorical = "Категориальный"
    }

    private enum Loss: String, CaseIterable {
        case squared = "Квадратичная ошибка"
        case absolute = "Абсолютное отклонение"
        case huber = "Функция Хьюбера"
    }

    private enum PredictorsPerSplit: String, CaseIterable {
        case all = "Все"
        case squareRoot = "Квадратный корень из числа предикторов"
        case percentage = "Процент от числа предикторов"
    }
    private enum ClassificationCriterion: String, CaseIterable {
        case likelihood = "MAXLKH", roc = "ROC", error = "MISCLASS"

        var title: String {
            switch self {
            case .likelihood: "Максимум правдоподобия"
            case .roc: "Максимум площади под ROC"
            case .error: "Минимум ошибок классификации"
            }
        }
    }

    let workspace: Workspace
    let discoversPredictors: Bool
    let classification: Bool
    let forest: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var response: String?
    @State private var event: Cell?
    @State private var classCriterion = ClassificationCriterion.likelihood
    @State private var eventThreshold = 0.5
    @State private var balanceClasses = false
    @State private var roc = true
    @State private var gain = true
    @State private var lift = true
    @State private var weight: String?
    @State private var roles: [String: Role] = [:]
    @State private var validation = CARTRegressionWindow.Validation.automatic
    @State private var folds: Int
    @State private var testFraction = 0.3
    @State private var validationColumn: String?
    @State private var testValue: Cell?
    @State private var loss = Loss.squared
    @State private var huberSwitch = 0.9
    @State private var trees = 300
    @State private var sizeByDepth = false
    @State private var leaves = 6
    @State private var depth = 6
    @State private var minimumLeaf = 3
    @State private var sampleFraction = 0.5
    @State private var bootstrapSize = 0
    @State private var minimumNodeSize = 0
    @State private var bootstrapSeed = 0
    @State private var predictorsPerSplit = PredictorsPerSplit.all
    @State private var predictorPercentage = 50
    @State private var automaticRate = true
    @State private var rate = 0.01
    @State private var submitted = false
    @State private var performance = true
    @State private var importance = true
    @State private var importancePercent = 100.0
    @State private var fits = true
    @State private var residuals = true
    @State private var percentResiduals = false
    @State private var largestResiduals = false
    @State private var largestResidualPercent = 20.0
    @State private var partialDependence = true
    @State private var partialDependenceCount = 4
    @State private var centersPartialDependence = true
    @State private var pairedDependence = true
    @State private var pairedDependenceCount = 2
    @State private var centersPairedDependence = true
    @State private var pairDisplay = TreeNetPairDisplay.surface
    @State private var removesImportant = false
    @State private var removalCount = 1
    @State private var removalSteps = 0
    @State private var protectedPredictors: Set<String> = []
    @State private var showsTrainingSelection = false

    init(workspace: Workspace, discoversPredictors: Bool = false, classification: Bool = false, forest: Bool = false) {
        self.workspace = workspace
        self.discoversPredictors = discoversPredictors
        self.classification = classification
        self.forest = forest
        if forest { _predictorsPerSplit = State(initialValue: .squareRoot) }
        _folds = State(initialValue: discoversPredictors ? 3 : 5)
    }

    private var columns: [Column] { workspace.activeSheet?.columns.filter { $0.kind != .dateSerial } ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private var responseColumns: [Column] { classification ? columns : numeric }
    private var responseLevels: [Cell] {
        guard classification, let column = columns.first(where: { $0.id == response }) else { return [] }
        var levels = Set<Cell>()
        for value in column.values where value != .missing && value != .text("") && value.number?.isFinite != false {
            levels.insert(value)
            if levels.count > 100 { return [] }
        }
        return levels.sorted {
            if let a = $0.number, let b = $1.number { return a < b }
            return $0.text < $1.text
        }
    }
    private var predictors: [Column] {
        columns.filter { $0.id != response && $0.id != weight && (!validation.usesIDs || $0.id != validationColumn) }
    }
    private var selectedPredictors: [Column] { predictors.filter { roles[$0.id, default: .excluded] != .excluded } }
    private var testValues: [Cell] {
        guard validation == .testIDs,
              let column = columns.first(where: { $0.id == validationColumn }) else { return [] }
        let values = Set(column.values.filter { $0 != .missing && $0.number?.isFinite != false })
        return values.count == 2 ? values.sorted { $0.text < $1.text } : []
    }
    private var validationOptions: [String]? {
        if validation == .folds, !(2...100).contains(folds) { return nil }
        return validation.clauses(folds: folds, fraction: testFraction, column: validationColumn,
                                  level: testValue.flatMap { testValues.contains($0) ? $0 : nil })
    }
    private var ready: Bool {
        if forest {
            return response != nil && !selectedPredictors.isEmpty && validationOptions != nil && (3...3000).contains(trees)
                && (bootstrapSize == 0 || bootstrapSize >= 5) && (minimumNodeSize == 0 || minimumNodeSize >= 2)
                && (0..<2_147_483_647).contains(bootstrapSeed) && (!classification || responseLevels.count >= 2)
                && (predictorsPerSplit != .percentage || (1...100).contains(predictorPercentage))
                && (!importance || (0...100).contains(importancePercent))
                && (!largestResiduals || (largestResidualPercent > 0 && largestResidualPercent <= 100))
                && !workspace.loading && workspace.sessionTask == nil
        }
        return response != nil && selectedPredictors.count >= (discoversPredictors ? 2 : 1)
            && validationOptions != nil && (1...4999).contains(trees) && minimumLeaf >= 3
            && (sizeByDepth ? (2...1000).contains(depth) : (2...2000).contains(leaves))
            && sampleFraction > 0 && sampleFraction <= 1 && (automaticRate || (0.0001...1).contains(rate))
            && (predictorsPerSplit != .percentage || (1...100).contains(predictorPercentage))
            && (loss != .huber || TreeNetRegression.huberSwitchRange.contains(huberSwitch))
            && (!importance || (0...100).contains(importancePercent))
            && (!partialDependence || (1...2048).contains(partialDependenceCount))
            && (!pairedDependence || (1...2048).contains(pairedDependenceCount))
            && (!discoversPredictors || (removalCount > 0 && removalSteps >= 0))
            && (!classification || (responseLevels.count >= 2 && (0...1).contains(eventThreshold)))
            && !workspace.loading && workspace.sessionTask == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Picker("Отклик", selection: $response) {
                    Text("Выберите столбец").tag(nil as String?)
                    ForEach(responseColumns) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
                }
                if classification, responseLevels.count == 2 {
                    Picker("Событие", selection: $event) {
                        Text("По умолчанию").tag(nil as Cell?)
                        ForEach(responseLevels, id: \.self) { Text($0.text).tag(Optional($0)) }
                    }
                }
                if !forest {
                    Picker("Веса", selection: $weight) {
                        Text("Без весов").tag(nil as String?)
                        ForEach(numeric.filter { $0.id != response }) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
                    }
                }
            }
            GroupBox("Предикторы") {
                ScrollView {
                    VStack {
                        ForEach(predictors) { column in
                            Picker("\(column.id) · \(column.name)", selection: Binding(
                                get: { roles[column.id, default: .excluded] },
                                set: { roles[column.id] = $0 }
                            )) {
                                ForEach(Role.allCases.filter { $0 != .continuous || column.kind == .numeric }, id: \.self) {
                                    Text($0.rawValue).tag($0)
                                }
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(height: 116)
            }
            Form {
                Picker("Валидация", selection: $validation) {
                    let choices = forest ? [.automatic, .holdout, .testIDs] : CARTRegressionWindow.Validation.allCases
                    ForEach(choices, id: \.self) { choice in
                        Text(forest && choice == .automatic ? "Out-of-bag" : choice.rawValue).tag(choice)
                    }
                }
                if validation == .folds { TextField("Число блоков", value: $folds, format: .number) }
                if validation == .holdout { TextField("Доля тестовой выборки", value: $testFraction, format: .number) }
                if validation.usesIDs {
                    Picker("Столбец валидации", selection: $validationColumn) {
                        Text("Выберите столбец").tag(nil as String?)
                        ForEach(columns.filter { $0.id != response && $0.id != weight }) {
                            Text("\($0.id) · \($0.name)").tag(Optional($0.id))
                        }
                    }
                }
                if validation == .testIDs {
                    Picker("Значение тестовых строк", selection: $testValue) {
                        Text("Выберите значение").tag(nil as Cell?)
                        ForEach(testValues, id: \.self) { Text($0.text).tag(Optional($0)) }
                    }
                }
                if classification {
                    if !forest {
                        Picker("Критерий выбора модели", selection: $classCriterion) {
                            ForEach(ClassificationCriterion.allCases.filter { $0 != .roc || responseLevels.count == 2 }, id: \.self) {
                                Text($0.title).tag($0)
                            }
                        }
                        if responseLevels.count == 2 { TextField("Порог события", value: $eventThreshold, format: .number) }
                    }
                    Toggle("Сбалансировать веса классов", isOn: $balanceClasses)
                } else if !forest {
                    Picker("Функция потерь", selection: $loss) {
                        ForEach(Loss.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if loss == .huber { TextField("Порог переключения", value: $huberSwitch, format: .number) }
                }
                TextField("Число деревьев", value: $trees, format: .number)
                if forest {
                    TextField("Размер подвыборки (0 — как обучающая выборка)", value: $bootstrapSize, format: .number)
                    TextField("Минимум наблюдений для разбиения (0 — автоматически)", value: $minimumNodeSize, format: .number)
                    TextField("База генератора (0 — из сессии)", value: $bootstrapSeed, format: .number)
                } else {
                    Picker("Ограничение дерева", selection: $sizeByDepth) {
                        Text("Конечные узлы").tag(false)
                        Text("Глубина").tag(true)
                    }
                    if sizeByDepth { TextField("Максимальная глубина", value: $depth, format: .number) }
                    else { TextField("Максимум конечных узлов", value: $leaves, format: .number) }
                    TextField("Минимальный размер узла", value: $minimumLeaf, format: .number)
                    TextField("Доля подвыборки", value: $sampleFraction, format: .number)
                }
                Picker("Предикторы для разбиения", selection: $predictorsPerSplit) {
                    ForEach(PredictorsPerSplit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if predictorsPerSplit == .percentage {
                    TextField("Процент предикторов", value: $predictorPercentage, format: .number)
                }
                if !forest {
                    Toggle("Автоматический темп обучения", isOn: $automaticRate)
                    if !automaticRate { TextField("Темп обучения", value: $rate, format: .number) }
                }
                if discoversPredictors {
                    DisclosureGroup("Отбор предикторов") {
                        Picker("Порядок исключения", selection: $removesImportant) {
                            Text("От наименее важных").tag(false)
                            Text("От наиболее важных").tag(true)
                        }
                        TextField("Предикторов за шаг", value: $removalCount, format: .number)
                        TextField("Максимум шагов (0 — без ограничения)", value: $removalSteps, format: .number)
                        Toggle("Показать качество на обучении", isOn: $showsTrainingSelection)
                        Menu("Оставить до последнего") {
                            ForEach(selectedPredictors) { column in
                                Toggle(column.name, isOn: Binding(get: { protectedPredictors.contains(column.id) }, set: { enabled in
                                    if enabled { protectedPredictors.insert(column.id) }
                                    else { protectedPredictors.remove(column.id) }
                                }))
                            }
                        }
                    }
                }
                DisclosureGroup("Графики") {
                    Toggle("Качество по числу деревьев", isOn: $performance)
                    Toggle("Важность предикторов", isOn: $importance)
                    if importance {
                        TextField("Процент важных предикторов (0 — все)", value: $importancePercent, format: .number)
                    }
                    if classification {
                        if !forest || responseLevels.count == 2 {
                            Toggle("ROC", isOn: $roc)
                            Toggle("Кривая gain", isOn: $gain)
                            Toggle("Кумулятивный lift", isOn: $lift)
                        }
                    } else {
                        Toggle("Прогноз и фактический отклик", isOn: $fits)
                        Toggle("Диаграмма размаха остатков", isOn: $residuals)
                        if residuals { Toggle("Процентные остатки", isOn: $percentResiduals) }
                    }
                    if !forest {
                        Toggle("Частичная зависимость по одному предиктору", isOn: $partialDependence)
                        if partialDependence {
                            TextField("Число важных предикторов", value: $partialDependenceCount, format: .number)
                            Toggle("Центрировать прогноз", isOn: $centersPartialDependence)
                        }
                        Toggle("Частичная зависимость по двум предикторам", isOn: $pairedDependence)
                        if pairedDependence {
                            TextField("Число пар", value: $pairedDependenceCount, format: .number)
                            Toggle("Центрировать прогноз пары", isOn: $centersPairedDependence)
                            Picker("Для числовой пары", selection: $pairDisplay) {
                                ForEach(TreeNetPairDisplay.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                        }
                    }
                }
                if forest, !classification {
                    DisclosureGroup("Результаты") {
                        Toggle("Доля ошибки от крупнейших остатков", isOn: $largestResiduals)
                        if largestResiduals {
                            TextField("Процент крупнейших остатков", value: $largestResidualPercent, format: .number)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(discoversPredictors ? "Выполнить отбор" : "Построить модель", action: submit).keyboardShortcut(.defaultAction)
                    .disabled(!ready)
            }
        }
        .padding(18)
        .frame(width: 494)
        .onChange(of: workspace.activeSheetID, initial: true) { _, _ in
            response = responseColumns.first?.id
            weight = nil
            roles.removeAll()
            protectedPredictors.removeAll()
            validationColumn = nil
        }
        .onChange(of: response) { _, value in
            event = nil
            if classCriterion == .roc, responseLevels.count != 2 { classCriterion = .likelihood }
            if value == weight { weight = nil }
            if value == validationColumn { validationColumn = nil }
        }
        .onChange(of: weight) { _, value in
            if value == validationColumn { validationColumn = nil }
        }
        .onChange(of: validationColumn) { _, _ in testValue = nil }
        .onChange(of: workspace.sessionTask == nil) { _, idle in
            if idle, submitted {
                submitted = false
                if workspace.sessionIssue == nil { dismiss() }
            }
        }
    }

    private var classificationEvent: [String] {
        guard responseLevels.count == 2 else { return [] }
        switch event {
        case .number(let value): return ["EVENT \(value)"]
        case .text(let value) where !value.contains(where: \.isNewline):
            return ["EVENT '\(value.replacingOccurrences(of: "'", with: "''"))'"]
        default: return []
        }
    }

    private func submit() {
        guard ready, let response, let validationOptions else { return }
        let verb = forest ? (classification ? "RCFOREST" : "RRFOREST") : (classification ? "BCTREE" : "BRTREE")
        var lines = [verb, "RESPONSE \(response)"]
        if !forest {
            lines += ["NTREE \(trees)", "SUBSAMPLE \(sampleFraction)", "NOTERMINAL \(minimumLeaf)",
                      sizeByDepth ? "MAXTDEPTH \(depth)" : "MAXNODE \(leaves)"]
        }
        for (role, keyword) in [(Role.continuous, "CONTINUOUS"), (.categorical, "CATEGORICAL")] {
            let ids = predictors.filter { roles[$0.id] == role }.map(\.id)
            if !ids.isEmpty { lines.append(keyword + " " + ids.joined(separator: " ")) }
        }
        if forest {
            lines.append(bootstrapSize == 0 ? "NTREE \(trees)" : "NTREE \(trees) \(bootstrapSize)")
            if minimumNodeSize > 0 { lines.append("NOSPLIT \(minimumNodeSize)") }
            if predictorsPerSplit == .all { lines.append("NPRED 0") }
            if predictorsPerSplit == .percentage { lines.append("NPRED \(predictorPercentage)") }
            lines += validationOptions
            if bootstrapSeed > 0 { lines.append("BRANDOMIZE \(bootstrapSeed)") }
            lines += ["NODEFAULT", "TMETHOD", "TRESPONSE", "TSUMMARY"]
            if importance { lines.append("GIMPORTANCE \(importancePercent)") }
            if classification {
                lines += ["SCTREE", "TCONFUSION"] + classificationEvent
                if balanceClasses { lines.append("CWEIGHT 2") }
                if performance { lines.append("GMISCLASSIFICATION") }
                if responseLevels.count == 2 {
                    if roc { lines.append("GROC") }
                    if gain { lines.append("GGAIN") }
                    if lift { lines.append("GLIFT 1") }
                }
            } else {
                lines.append("SRRTREE \(trees)")
                if performance { lines.append("GRSQ") }
                if fits { lines.append("GFIT") }
                if residuals {
                    lines.append("GRBOX")
                    if percentResiduals { lines.append("RTYPE 2") }
                }
                if largestResiduals { lines.append("TPERROR \(largestResidualPercent)") }
            }
            workspace.paneMode = .dataAndOutput
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n  ") + ".",
                                 action: classification ? RandomForestClassification.menuTitle : RandomForestRegression.menuTitle)
            return
        }
        if let weight { lines.append("WEIGHT \(weight)") }
        if classification {
            lines.append(classCriterion.rawValue)
            if responseLevels.count == 2 {
                lines.append("CTHRESHOLD \(eventThreshold)")
                lines += classificationEvent
            }
            if balanceClasses { lines.append("CWEIGHT 2") }
        } else {
            if loss == .absolute { lines.append("LAD") }
            if loss == .huber { lines.append("HUBER \(huberSwitch)") }
        }
        if !automaticRate { lines.append("LRATE \(rate)") }
        if predictorsPerSplit == .squareRoot { lines.append("NPRED 0") }
        if predictorsPerSplit == .percentage { lines.append("NPRED \(predictorPercentage)") }
        lines += validationOptions
        if discoversPredictors {
            lines += [removesImportant ? "TOP" : "BOTTOM", "PCOUNT \(removalCount)"]
            if removalSteps > 0 { lines.append("NSTEP \(removalSteps)") }
            let core = selectedPredictors.map(\.id).filter(protectedPredictors.contains)
            if !core.isEmpty { lines.append("CORE " + core.joined(separator: " ")) }
            if showsTrainingSelection { lines.append("BOTH") }
        }
        if classification {
            lines += ["NODEFAULT", "TMETHOD", "TRESPONSE", "TSUMMARY", "TCONFUSION", "SBCTREE"]
            if performance { lines.append("GLIKELIHOOD") }
            if importance { lines.append("GIMPORTANCE \(importancePercent)") }
            if roc { lines.append("GROC") }
            if gain { lines.append("GGAIN") }
            if lift { lines.append("GLIFT 1") }
        } else {
            if !performance || !importance || !fits || !residuals {
                lines += ["NODEFAULT", "TMETHOD", "TSUMMARY"]
            }
            if performance { lines.append("GRSQ") }
            if importance { lines.append("GIMPORTANCE \(importancePercent)") }
            if fits { lines.append("GFIT") }
            if residuals {
                lines.append("GRBOX")
                if percentResiduals { lines.append("RTYPE 2") }
            }
            lines.append("SBRTREE")
        }
        if partialDependence {
            lines.append("GOPART \(partialDependenceCount) \(centersPartialDependence ? 1 : 2)")
        }
        if pairedDependence, selectedPredictors.count > 1 {
            lines.append("GTPART \(pairedDependenceCount) \(centersPairedDependence ? 1 : 2)")
            if pairDisplay.styles.contains(.surface) { lines.append("SURFACE") }
            if pairDisplay.styles.contains(.contour) { lines.append("GCONTOUR") }
        }
        workspace.paneMode = .dataAndOutput
        submitted = true
        let action: String
        if classification { action = discoversPredictors ? TreeNetClassification.predictorMenuTitle : TreeNetClassification.menuTitle }
        else { action = discoversPredictors ? TreeNetRegression.predictorMenuTitle : TreeNetRegression.menuTitle }
        workspace.runSession(lines.joined(separator: ";\n  ") + ".", action: action)
    }
}
