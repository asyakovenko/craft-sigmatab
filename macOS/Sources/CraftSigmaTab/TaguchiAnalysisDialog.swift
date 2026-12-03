import SigmaCore
import SwiftUI

struct TaguchiAnalysisDialog: View {
    enum Mode { case define, analyze, predict }
    let mode: Mode
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var factors = Set<String>()
    @State private var responses = Set<String>()
    @State private var signal = ""
    @State private var goal = TaguchiAnalysis.Goal.nominal
    @State private var reference = 0
    @State private var signalValue = "0"
    @State private var responseValue = "0"
    @State private var adjusted = false
    @State private var logDeviation = false
    @State private var model = true
    @State private var graphs = false
    @State private var interactions = ""
    @State private var levels: [String: Cell] = [:]
    @State private var issue: String?
    @State private var submitted = false

    private var sheet: Worksheet? { workspace.activeSheet }

    private var saved: [TaguchiAnalysis.SavedModel] {
        guard let sheet else { return [] }
        return workspace.project?.runs.last {
            $0.worksheetID == sheet.id && $0.worksheetRevision == sheet.dataRevision && $0.taguchiModels?.isEmpty == false
        }?.taguchiModels ?? []
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                if mode == .predict {
                    ForEach(TaguchiAnalysis.predictors(in: saved)) { predictor in
                        Picker(predictor.name, selection: Binding(get: {
                            levels[predictor.id] ?? predictor.levels.first ?? .missing
                        }, set: { levels[predictor.id] = $0 })) {
                            ForEach(predictor.levels, id: \.self) { Text($0.text).tag($0) }
                        }
                    }
                    if saved.isEmpty { Text("Сначала выполните анализ Тагути с линейными моделями.") }
                } else if let sheet {
                    Section("Управляемые факторы") {
                        columns(sheet.columns.filter { $0.kind != .dateSerial && $0.id != signal && !responses.contains($0.id) },
                                selected: $factors)
                    }
                    Picker("Сигнальный фактор", selection: $signal) {
                        Text("Без сигнала").tag("")
                        ForEach(sheet.columns.filter { $0.kind == .numeric && !factors.contains($0.id) && !responses.contains($0.id) }) {
                            Text($0.name).tag($0.id)
                        }
                    }
                    if mode == .analyze {
                        Section("Отклики при разных условиях шума") {
                            columns(sheet.columns.filter { $0.kind == .numeric && !factors.contains($0.id) && $0.id != signal },
                                    selected: $responses)
                        }
                        if signal.isEmpty {
                            Picker("Цель отношения сигнал/шум", selection: $goal) {
                                ForEach(TaguchiAnalysis.Goal.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                        } else {
                            Picker("Опорная точка", selection: $reference) {
                                Text("Фиксированная").tag(0)
                                Text("Средний отклик на уровне сигнала").tag(1)
                                Text("Свободный интерсепт").tag(2)
                            }
                            if reference < 2 { TextField("Опорный уровень сигнала", text: $signalValue) }
                            if reference == 0 { TextField("Опорный отклик", text: $responseValue) }
                        }
                        if !signal.isEmpty || goal == .nominal { Toggle("Скорректированное отношение сигнал/шум", isOn: $adjusted) }
                        Toggle("Логарифм стандартного отклонения", isOn: $logDeviation)
                        Toggle("Линейные модели и ANOVA", isOn: $model)
                        Toggle("Графики главных эффектов", isOn: $graphs)
                        if model { TextField("Взаимодействия, например C1*C2", text: $interactions) }
                    }
                }
            }
            .formStyle(.grouped)
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .define ? "Определить план" : "Выполнить", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(workspace.loading || workspace.sessionTask != nil || sheet == nil
                              || (mode == .predict ? saved.isEmpty : factors.count < 2 || (mode == .analyze && responses.isEmpty)))
            }
        }
        .padding(18)
        .frame(width: 550, height: mode == .analyze ? 620 : 430)
        .onAppear {
            if let design = sheet?.taguchiPlan {
                factors = Set(design.factors)
                signal = design.signal ?? ""
                interactions = design.interactions.compactMap { pair -> String? in
                    guard design.factors.indices.contains(pair.first), design.factors.indices.contains(pair.second) else { return nil }
                    return design.factors[pair.first] + "*" + design.factors[pair.second]
                }.joined(separator: " ")
            }
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func columns(_ columns: [Column], selected: Binding<Set<String>>) -> some View {
        ScrollView {
            VStack(alignment: .leading) {
                ForEach(columns) { column in
                    Toggle("\(column.id)  \(column.name)", isOn: Binding(get: {
                        selected.wrappedValue.contains(column.id)
                    }, set: { enabled in
                        if enabled { selected.wrappedValue.insert(column.id) }
                        else { selected.wrappedValue.remove(column.id) }
                    }))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 110)
    }

    private func run() {
        guard workspace.commitEditing(), let sheet else { return }
        do {
            let ids = sheet.columns.map(\.id)
            let selected = ids.filter(factors.contains)
            switch mode {
            case .define:
                let design = try TaguchiAnalysis.define(in: sheet, factorIDs: selected, signalID: signal.isEmpty ? nil : signal)
                workspace.changeWorkbook(TaguchiAnalysis.customTitle) { book in
                    try book.replaceSheet(design)
                    return design.id
                }
                if workspace.error == nil { dismiss() }
            case .analyze:
                let modelTerms = try interactionTerms(selected)
                let inputs = ids.filter(responses.contains)
                var lines = ["ROBUST " + inputs.joined(separator: " ") + " = " + (selected + modelTerms).joined(separator: " ")]
                if signal.isEmpty {
                    lines.append(goal.rawValue)
                } else {
                    lines.append("DYNAMIC " + signal)
                    switch reference {
                    case 0: lines += ["SREF \(try number(signalValue))", "YREF \(try number(responseValue))"]
                    case 1: lines.append("EACHREF \(try number(signalValue))")
                    default: lines.append("NOREF")
                    }
                }
                if adjusted && (!signal.isEmpty || goal == .nominal) { lines.append("ADJUST") }
                if logDeviation { lines.append("LOGSTD") }
                lines += ["TSN", "TSTDS", signal.isEmpty ? "TMEANS" : "TSLOPES"]
                if model { lines += ["DOE", "ASN", "ASTDS", signal.isEmpty ? "AMEANS" : "ASLOPES"] }
                if graphs { lines += ["GSN", "GSTDS", signal.isEmpty ? "GMEANS" : "GSLOPES"] }
                issue = nil
                submitted = true
                workspace.runSession(lines.joined(separator: ";\n") + ".", action: TaguchiAnalysis.title)
            case .predict:
                workspace.addResult(try TaguchiAnalysis.predict(saved, levels: levels, in: sheet))
                dismiss()
            }
        } catch { issue = error.localizedDescription }
    }

    private func number(_ text: String) throws -> Double {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
            throw SigmaError.invalid("Укажите числовое значение опорной точки.")
        }
        return value
    }

    private func interactionTerms(_ selected: [String]) throws -> [String] {
        guard model else { return [] }
        let terms = interactions.uppercased().split { $0.isWhitespace || $0 == "," }
        for term in terms {
            let pair = term.split(separator: "*").map(String.init)
            guard pair.count == 2, pair[0] != pair[1], pair.allSatisfy(selected.contains) else {
                throw SigmaError.invalid("Укажите пары столбцов факторов через *, например C1*C2.")
            }
        }
        return terms.map(String.init)
    }
}
