import SigmaCore
import SwiftUI

struct CARTRegressionWindow: View {
    private enum Role: String, CaseIterable {
        case excluded = "Не использовать"
        case continuous = "Числовой"
        case categorical = "Категориальный"
    }

    private struct CostPair: Hashable {
        let actual: Cell
        let predicted: Cell
    }

    enum Validation: String, CaseIterable {
        case automatic = "Автоматически"
        case folds = "Кросс-валидация"
        case foldIDs = "Кросс-валидация по столбцу"
        case holdout = "Тестовая выборка"
        case testIDs = "Тестовая выборка по столбцу"
        case none = "Без проверки"

        var usesIDs: Bool { self == .foldIDs || self == .testIDs }

        func clauses(folds: Int, fraction: Double, column: String?, level: Cell?) -> [String]? {
            switch self {
            case .automatic: return []
            case .none: return ["NTEST"]
            case .folds:
                return (2...1000).contains(folds) ? ["CVTEST \(folds)", "RANDOMIZE 12345"] : nil
            case .holdout:
                return fraction > 0 && fraction < 1 ? ["TEST \(fraction)", "RANDOMIZE 12345"] : nil
            case .foldIDs:
                return column.map { ["CVTEST \($0)"] }
            case .testIDs:
                guard let column, let level else { return nil }
                switch level {
                case .number(let value) where value.isFinite:
                    return ["TEST \(column) \(value)"]
                case .text(let value) where !value.contains(where: \.isNewline):
                    let escaped = value.replacingOccurrences(of: "'", with: "''")
                    return ["TEST \(column) '\(escaped)'"]
                default: return nil
                }
            }
        }
    }

    let workspace: Workspace
    var classification = false
    @Environment(\.dismiss) private var dismiss
    @State private var response: String?
    @State private var weights: String?
    @State private var roles: [String: Role] = [:]
    @State private var validation = Validation.automatic
    @State private var validationID: String?
    @State private var testLevel: Cell?
    @State private var storeSample = false
    @State private var absolute = false
    @State private var observedPriors = false
    @State private var classificationCriterion = CARTRegression.ClassificationCriterion.gini
    @State private var showsConfusion = true
    @State private var showsMisclassification = true
    @State private var confusionRates: Set<String> = ["TPOSITIVE", "FPOSITIVE", "FNEGATIVE", "TNEGATIVE"]
    private let rateOptions = [("TPOSITIVE", "Доля истинно положительных (TPR)"),
                               ("FPOSITIVE", "Доля ложноположительных (FPR)"),
                               ("FNEGATIVE", "Доля ложноотрицательных (FNR)"),
                               ("TNEGATIVE", "Доля истинно отрицательных (TNR)")]
    @State private var editingCosts = false
    @State private var classCosts: [CostPair: Double] = [:]
    @State private var costActual: Cell?
    @State private var costPredicted: Cell?
    @State private var costAmount = 1.0
    @State private var cumulativeLift = true
    @State private var importancePercent = 100.0
    @State private var responseBoxplot = false
    @State private var terminalErrorPlot = false
    @State private var terminalResidualPlot = false
    @State private var fitsPlot = false
    @State private var residualBoxPlot = false
    @State private var showsLargestResiduals = false
    @State private var largestResidualPercent = 20.0
    @State private var showsTerminalStatistics = false
    @State private var terminalStatisticCount = 5
    @State private var showsTerminalCriteria = false
    @State private var terminalCriteriaCount = 5
    @State private var terminalSelection = 1
    @State private var percentResiduals = false
    @State private var sortNodesByError = true
    @State private var event: Cell?
    @State private var folds = 10
    @State private var fraction = 0.3
    @State private var minimumParent = 10
    @State private var minimumLeaf = 3
    @State private var maximumLeaves = 1024
    @State private var missingValuePenalty = 0.0
    @State private var categoryPenalty = 0.0
    @State private var submitted = false

    private var columns: [Column] {
        workspace.activeSheet?.columns.filter { $0.kind != .dateSerial } ?? []
    }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    private var responseColumns: [Column] { classification ? columns : numeric }
    private var events: [Cell] {
        guard classification, let column = responseColumns.first(where: { $0.id == response }) else { return [] }
        var levels = Set<Cell>()
        for cell in column.values where cell != .missing && cell.number?.isFinite != false {
            levels.insert(cell)
            if levels.count > 2 { return [] }
        }
        return levels.count == 2 ? levels.sorted { $0.text < $1.text } : []
    }

    private var costLevels: [Cell] {
        guard let response = responseColumns.first(where: { $0.id == response }),
              let sheet = workspace.activeSheet else { return [] }
        let weight = numeric.first { $0.id == weights }
        let levels = Set(response.values.prefix(sheet.rowCount).enumerated().compactMap { row, value -> Cell? in
            if let weight {
                guard weight.values.indices.contains(row), let number = weight.values[row].number,
                      number.isFinite, number > 0 else { return nil }
            }
            return value != .missing && value.number?.isFinite != false ? value : nil
        })
        return levels.sorted { lhs, rhs in
            if let left = lhs.number, let right = rhs.number { return left < right }
            return lhs.text < rhs.text
        }
    }

    private var costPair: CostPair? {
        guard let costActual, let costPredicted, costActual != costPredicted else { return nil }
        return CostPair(actual: costActual, predicted: costPredicted)
    }

    private var costOptions: some View {
        let levels = costLevels
        return Form {
            Picker("Фактический класс", selection: $costActual) {
                Text("Выберите класс").tag(nil as Cell?)
                ForEach(levels, id: \.self) { Text($0.text).tag(Optional($0)) }
            }
            Picker("Предсказанный класс", selection: $costPredicted) {
                Text("Выберите класс").tag(nil as Cell?)
                ForEach(levels.filter { $0 != costActual }, id: \.self) { Text($0.text).tag(Optional($0)) }
            }
            TextField("Стоимость", value: $costAmount, format: .number)
                .disabled(costPair == nil)
            Button("Сохранить стоимость") {
                if let costPair { classCosts[costPair] = costAmount == 1 ? nil : costAmount }
            }
            .disabled(costPair == nil || costAmount <= 0 || !costAmount.isFinite)
        }
        .padding(16)
        .frame(width: 365)
        .onChange(of: costActual) { _, actual in
            if actual == costPredicted { costPredicted = nil }
        }
        .onChange(of: costPair, initial: true) { _, pair in
            costAmount = pair.flatMap { classCosts[$0] } ?? 1
        }
    }
    private var validationColumns: [Column] { columns.filter { $0.id != response && $0.id != weights } }
    private var idColumn: Column? {
        validation.usesIDs ? validationColumns.first { $0.id == validationID } : nil
    }
    private var predictors: [Column] {
        let excludedID = idColumn?.id
        return validationColumns.filter { $0.id != excludedID }
    }
    private var testLevels: [Cell] {
        guard validation == .testIDs, let idColumn,
              let outcome = responseColumns.first(where: { $0.id == response }) else { return [] }
        let weight = numeric.first { $0.id == weights }
        var levels: [Cell] = []
        for (row, value) in outcome.values.enumerated() where value != .missing && value.number?.isFinite != false {
            if let weight {
                guard weight.values.indices.contains(row), let number = weight.values[row].number,
                      number.isFinite, number > 0 else { continue }
            }
            guard idColumn.values.indices.contains(row) else { return [] }
            let level = idColumn.values[row]
            guard level != .missing, level.number?.isFinite != false else { return [] }
            if !levels.contains(level) { levels.append(level) }
            if levels.count > 2 { return [] }
        }
        return levels
    }
    private func validationClauses(levels: [Cell]) -> [String]? {
        let level = testLevel.flatMap { levels.count == 2 && levels.contains($0) ? $0 : nil }
        return validation.clauses(folds: folds, fraction: fraction, column: idColumn?.id, level: level)
    }
    private var sampleDestination: String? {
        workspace.activeSheet.flatMap(Self.sampleDestination)
    }
    static func sampleDestination(in sheet: Worksheet) -> String? {
        guard sheet.columns.count < 2048 else { return nil }
        let names = sheet.columns.map(\.name)
        return (1...2048).lazy.map { $0 == 1 ? "Sample_Id" : "Sample_Id_\($0)" }.first { candidate in
            !names.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
        }
    }
    private var busy: Bool { workspace.loading || workspace.sessionTask != nil }
    private var validModel: Bool {
        responseColumns.contains { $0.id == response } && predictors.contains { roles[$0.id, default: .excluded] != .excluded }
            && minimumParent >= 2 && minimumLeaf >= 1 && (1...1024).contains(maximumLeaves)
            && (0...2).contains(missingValuePenalty) && (0...5).contains(categoryPenalty)
            && (0...100).contains(importancePercent)
            && (classification || !showsLargestResiduals || (largestResidualPercent > 0 && largestResidualPercent <= 100))
            && (!showsTerminalStatistics || terminalStatisticCount > 0)
            && (!showsTerminalCriteria || terminalCriteriaCount > 0)
    }

    var body: some View {
        let levels = testLevels
        let availableEvents = events
        VStack(alignment: .leading, spacing: 14) {
            Form {
                Picker("Отклик", selection: $response) {
                    Text("Выберите столбец").tag(nil as String?)
                    ForEach(responseColumns) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
                }
                Picker("Веса", selection: $weights) {
                    Text("Без весов").tag(nil as String?)
                    ForEach(numeric.filter { $0.id != response }) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
                }
            }
            GroupBox("Предикторы") {
                ScrollView {
                    VStack(alignment: .leading) {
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                .frame(height: 135)
            }
            Form {
                if classification {
                    Picker("Деление узлов", selection: $classificationCriterion) {
                        ForEach(CARTRegression.ClassificationCriterion.allCases, id: \.self) { criterion in
                            Text(criterion.title).tag(criterion)
                        }
                    }
                    .help("Для отклика с двумя классами Twoing эквивалентен критерию Джини.")
                    Picker("Априорные вероятности", selection: $observedPriors) {
                        Text("Равные").tag(false)
                        Text("По частотам классов").tag(true)
                    }
                    Button("Стоимости ошибок…") { editingCosts = true }
                        .disabled(response == nil || classificationCriterion == .probability)
                        .popover(isPresented: $editingCosts) { costOptions }
                    if !availableEvents.isEmpty {
                        Picker("Событие", selection: $event) {
                            Text("Автоматически").tag(nil as Cell?)
                            ForEach(availableEvents, id: \.self) { Text($0.text).tag(Optional($0)) }
                        }
                    }
                    if classificationCriterion != .probability {
                        Toggle("Матрица ошибок", isOn: $showsConfusion)
                        if showsConfusion, !availableEvents.isEmpty {
                            ForEach(rateOptions, id: \.0) { code, label in
                                Toggle(label, isOn: Binding(
                                    get: { confusionRates.contains(code) },
                                    set: { enabled in
                                        if enabled { confusionRates.insert(code) }
                                        else if confusionRates.count > 1 { confusionRates.remove(code) }
                                    }
                                ))
                            }
                        }
                        Toggle("Ошибки классификации", isOn: $showsMisclassification)
                    }
                    Picker("График lift", selection: $cumulativeLift) {
                        Text("Кумулятивный").tag(true)
                        Text("По группам").tag(false)
                    }
                } else {
                    Picker("Деление узлов", selection: $absolute) {
                        Text("Наименьшие квадраты").tag(false)
                        Text("Наименьшие абсолютные отклонения").tag(true)
                    }
                }
                Toggle(classification ? "Эффективность классификации по конечным узлам" : "Прогноз и ошибки по конечным узлам",
                       isOn: $showsTerminalStatistics)
                Toggle("Критерии отнесения к конечным узлам", isOn: $showsTerminalCriteria)
                if showsTerminalStatistics || showsTerminalCriteria {
                    Picker("Какие узлы показать", selection: $terminalSelection) {
                        Text("Лучшие").tag(1)
                        Text("Худшие").tag(2)
                        Text("Лучшие и худшие").tag(3)
                    }
                }
                if showsTerminalStatistics {
                    TextField(classification ? "Число узлов в таблице эффективности" : "Число узлов в таблице ошибок", value: $terminalStatisticCount, format: .number)
                }
                if showsTerminalCriteria {
                    TextField("Число узлов в таблице критериев", value: $terminalCriteriaCount, format: .number)
                }
                if !classification {
                    Toggle("Диаграмма размаха отклика по конечным узлам", isOn: $responseBoxplot)
                    Toggle("Ошибка по конечным узлам", isOn: $terminalErrorPlot)
                    Toggle("Остатки по конечным узлам", isOn: $terminalResidualPlot)
                    Toggle("Прогноз и фактический отклик", isOn: $fitsPlot)
                    Toggle("Диаграмма размаха остатков", isOn: $residualBoxPlot)
                    Toggle("Доля ошибки от крупнейших остатков", isOn: $showsLargestResiduals)
                    if showsLargestResiduals {
                        TextField("Крупнейшие остатки, %", value: $largestResidualPercent, format: .number)
                    }
                    if terminalResidualPlot || residualBoxPlot {
                        Picker("Вид остатков", selection: $percentResiduals) {
                            Text("Обычные").tag(false)
                            Text("Процентные").tag(true)
                        }
                    }
                    if responseBoxplot || terminalErrorPlot || terminalResidualPlot {
                        Toggle("Упорядочить узлы по ошибке", isOn: $sortNodesByError)
                    }
                }
                TextField("Важность предикторов, %", value: $importancePercent, format: .number)
                    .help("100 — все важные предикторы. 0 — все предикторы, включая нулевую важность.")
                Picker("Проверка модели", selection: $validation) {
                    ForEach(Validation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if validation == .folds { TextField("Число блоков", value: $folds, format: .number) }
                if validation == .holdout {
                    TextField("Доля тестовой выборки", value: $fraction, format: .percent)
                }
                if validation.usesIDs {
                    Picker("Столбец идентификаторов", selection: $validationID) {
                        Text("Выберите столбец").tag(nil as String?)
                        ForEach(validationColumns) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
                    }
                }
                if validation == .testIDs, idColumn != nil {
                    if levels.count == 2 {
                        Picker("Значение для тестовых строк", selection: $testLevel) {
                            Text("Выберите значение").tag(nil as Cell?)
                            ForEach(levels, id: \.self) { Text($0.text).tag(Optional($0)) }
                        }
                    } else {
                        Text("В строках анализа требуется два значения идентификатора без пропусков.")
                            .foregroundStyle(.secondary)
                    }
                }
                if validation != .none {
                    Toggle("Сохранить идентификаторы в новом столбце", isOn: $storeSample)
                    if storeSample, sampleDestination == nil {
                        Text("На листе нет свободного столбца.").foregroundStyle(.secondary)
                    }
                }
                TextField("Минимум строк для разбиения", value: $minimumParent, format: .number)
                TextField("Минимум строк в конечном узле", value: $minimumLeaf, format: .number)
                TextField("Максимум конечных узлов", value: $maximumLeaves, format: .number)
                TextField("Штраф за пропуски", value: $missingValuePenalty, format: .number)
                    .help("От 0 до 2")
                TextField("Штраф за число категорий", value: $categoryPenalty, format: .number)
                    .help("От 0 до 5")
            }
            if submitted, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Рассчитать", action: run).keyboardShortcut(.defaultAction)
                    .disabled(busy || !validModel || validationClauses(levels: levels) == nil
                        || (storeSample && validation != .none && sampleDestination == nil))
            }
        }
        .padding(20)
        .frame(width: 550)
        .onAppear(perform: reset)
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: response) {
            event = nil
            classCosts = [:]
            costActual = nil
            costPredicted = nil
            if weights == response { weights = nil }
            if validationID == response { validationID = nil }
        }
        .onChange(of: weights) {
            if validationID == weights { validationID = nil }
            classCosts = [:]
            costActual = nil
            costPredicted = nil
        }
        .onChange(of: validationID) { testLevel = nil }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func reset() {
        response = responseColumns.first?.id
        weights = nil
        event = nil
        classCosts = [:]
        costActual = nil
        costPredicted = nil
        validationID = nil
        testLevel = nil
        roles = [:]
        if predictors.count == 1, let predictor = predictors.first {
            roles[predictor.id] = predictor.kind == .numeric ? .continuous : .categorical
        }
        submitted = false
    }

    private func run() {
        guard validModel, let response, let validationClauses = validationClauses(levels: testLevels) else { return }
        var lines = [classification ? "CTREE" : "RTREE", "RESPONSE \(response)"]
        if classification, let event, events.contains(event) {
            switch event {
            case .number(let value): lines.append("EVENT \(value)")
            case .text(let value) where !value.contains(where: \.isNewline):
                lines.append("EVENT '\(value.replacingOccurrences(of: "'", with: "''"))'")
            default: return
            }
        }
        for (role, keyword) in [(Role.continuous, "CONTINUOUS"), (.categorical, "CATEGORICAL")] {
            let ids = predictors.filter { roles[$0.id] == role }.map(\.id)
            if !ids.isEmpty { lines.append(keyword + " " + ids.joined(separator: " ")) }
        }
        if let weights { lines.append("WEIGHT \(weights)") }
        if classification {
            lines += [classificationCriterion.rawValue, observedPriors ? "FPRIOR" : "EPRIOR", cumulativeLift ? "GLIFT 1" : "GLIFT 2"]
            if classificationCriterion != .probability {
                if !showsConfusion || !showsMisclassification {
                    lines += ["NODEFAULT", "TMETHOD", "TRESPONSE", "TSUMMARY", "GTDIAG", "GCOST", "GROC", "GGAIN"]
                }
                if showsConfusion {
                    lines.append("TCONFUSION")
                    if !events.isEmpty {
                        lines += rateOptions.map(\.0).filter(confusionRates.contains)
                    }
                }
                if showsMisclassification { lines.append("TMISSCLASS") }
            }
            if !classCosts.isEmpty, classificationCriterion != .probability {
                let positions = Dictionary(uniqueKeysWithValues: costLevels.enumerated().map { ($0.element, $0.offset + 1) })
                let entries = classCosts.compactMap { pair, amount -> (Int, Int, Double)? in
                    guard let predicted = positions[pair.predicted], let actual = positions[pair.actual] else { return nil }
                    return (actual, predicted, amount)
                }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
                if !entries.isEmpty {
                    lines.append("COST " + entries.map { "\($0.1) \($0.0) \($0.2)" }.joined(separator: " "))
                }
            }
        } else {
            lines.append(absolute ? "LAD" : "LSE")
            if responseBoxplot { lines.append("GBOX") }
            if terminalErrorPlot { lines.append("GERROR") }
            if terminalResidualPlot { lines.append("GRESIDUAL") }
            if fitsPlot { lines.append("GFIT") }
            if residualBoxPlot { lines.append("GRBOX") }
            if showsLargestResiduals { lines.append("TPERROR \(largestResidualPercent)") }
            if (terminalResidualPlot || residualBoxPlot), percentResiduals { lines.append("RTYPE 2") }
            if (responseBoxplot || terminalErrorPlot || terminalResidualPlot), sortNodesByError { lines.append("SORT") }
        }
        if showsTerminalStatistics || showsTerminalCriteria { lines.append("TNTYPE \(terminalSelection)") }
        if showsTerminalStatistics { lines.append("\(classification ? "TEFFECTIVE" : "TRSTAT") \(terminalStatisticCount)") }
        if showsTerminalCriteria { lines.append("TCRITERIA \(terminalCriteriaCount)") }
        lines.append("GIMPORTANCE \(importancePercent)")
        lines += validationClauses
        if storeSample, validation != .none {
            guard let sampleDestination else { return }
            lines.append("SSAMPLE '\(sampleDestination)'")
        }
        lines += ["NOSPLIT \(minimumParent)", "NOTERMINAL \(minimumLeaf)", "NLIMIT \(maximumLeaves)"]
        if missingValuePenalty > 0 { lines.append("MPENALTY \(missingValuePenalty)") }
        if categoryPenalty > 0 { lines.append("CPENALTY \(categoryPenalty)") }
        if workspace.paneMode != .dataAndOutput { workspace.paneMode = .dataAndOutput }
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n  ") + ".",
                             action: classification ? CARTRegression.classificationTitle : CARTRegression.title)
    }
}
