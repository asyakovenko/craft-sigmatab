import SigmaCore
import SwiftUI

struct FactorialCubePlotDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var fitted = false
    @State private var response = ""
    @State private var selected = Set<String>()
    @State private var title = ""
    @State private var submitted = false

    private var sheet: Worksheet? { workspace.activeSheet }
    private var layout: FactorialAnalysis.Layout? {
        guard let layout = sheet?.factorialLayout, layout.isGeneralFull != true else { return nil }
        return layout
    }

    private var models: [String: PredictionFit] {
        guard let sheet else { return [:] }
        var latest: [String: PredictionFit] = [:]
        var seen = Set<String>()
        for run in (workspace.project?.runs ?? []).reversed() where run.worksheetID == sheet.id {
            guard let fit = FactorialCubePlot.fittedModel(in: run) else { continue }
            let identity = fit.responseIdentity
            guard let id = identity.id ?? sheet.columns.first(where: { $0.name == identity.name })?.id,
                  seen.insert(id).inserted, run.worksheetRevision == sheet.dataRevision else { continue }
            latest[id] = fit
        }
        return latest
    }

    private var factors: [Column] {
        guard let sheet, let layout else { return [] }
        let modelFactors = models[response].map { Set(FactorialCubePlot.fittedTerms(in: $0).joined()) } ?? []
        return layout.factors.compactMap { id in
            guard layout.levels[id]?.count == 2, !fitted || modelFactors.contains(id) else { return nil }
            return sheet.columns.first { $0.id == id }
        }
    }

    private var responses: [Column] {
        guard let sheet, let layout else { return [] }
        let reserved = Set(layout.factors + [layout.center, layout.block, layout.runOrder, layout.standardOrder].compactMap { $0 })
        return sheet.columns.filter { fitted ? models[$0.id] != nil : $0.kind == .numeric && !reserved.contains($0.id) }
    }

    var body: some View {
        let model = models[response]
        Form {
            Picker("Тип средних", selection: $fitted) {
                Text("По данным").tag(false)
                Text("Расчётные").tag(true)
            }.pickerStyle(.segmented)
            Picker("Отклик", selection: $response) {
                Text(fitted ? "Выберите отклик" : "Только точки плана").tag("")
                ForEach(responses) { Text($0.name).tag($0.id) }
            }
            if layout == nil {
                Text("Выберите лист с двухуровневым факторным планом.").foregroundStyle(.secondary)
            } else if fitted && responses.isEmpty {
                Text("Подгоните актуальную модель факторного плана на этом листе.").foregroundStyle(.secondary)
            }
            if fitted, let model {
                DisclosureGroup("Сведения о модели") {
                    let names = Dictionary(uniqueKeysWithValues: model.predictors.map { ($0.id, $0.name) })
                    Text(FactorialCubePlot.fittedTerms(in: model).map { term in
                        term.map { names[$0] ?? $0 }.joined(separator: " × ")
                    }.joined(separator: ", ")).textSelection(.enabled)
                    Text("Модель актуальна").foregroundStyle(.secondary)
                }
            }
            Section("Факторы на графике") {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(factors) { factor in
                            Toggle(factor.name, isOn: Binding(
                                get: { selected.contains(factor.id) },
                                set: { use in
                                    if use { selected.insert(factor.id) }
                                    else { selected.remove(factor.id) }
                                }
                            )).toggleStyle(.checkbox)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 185)
            }
            TextField("Заголовок графика", text: $title)
            if submitted, let error = workspace.sessionIssue ?? workspace.error {
                Text(error).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить", action: run).keyboardShortcut(.defaultAction)
                    .disabled(!(2...8).contains(selected.count) || (fitted && model == nil)
                              || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .formStyle(.grouped)
        .frame(width: 510, height: 475)
        .onAppear(perform: selectFactors)
        .onChange(of: fitted) { _, usesModel in
            response = usesModel ? responses.first?.id ?? "" : ""
            selectFactors()
        }
        .onChange(of: response) { _, _ in if fitted { selectFactors() } }
        .onChange(of: workspace.sessionTask == nil) { _, done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func selectFactors() {
        selected = Set(factors.prefix(8).map(\.id))
    }

    private func quote(_ value: String) -> String {
        let singleLine = value.components(separatedBy: .newlines).joined(separator: " ")
        return "\"" + singleLine.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private func run() {
        guard workspace.commitEditing(), let layout else { return }
        let ids = factors.map(\.id).filter(selected.contains)
        guard (2...8).contains(ids.count) else { return }
        let arguments = ids.joined(separator: " ")
        var lines: [String]
        if fitted {
            guard models[response] != nil else { return }
            lines = ["MFFCUBE " + response, "FACTORS " + arguments]
        } else {
            lines = ["FFCUBE " + arguments, layout.coded ? "INUNIT 0" : "INUNIT 1"]
            if let center = layout.center { lines.append("CTPT " + center) }
            let levels = ids.flatMap { layout.levels[$0] ?? [] }.map { cell in
                if let number = cell.number { return String(number) }
                return quote(cell.text)
            }
            lines.append("LEVELS " + levels.joined(separator: " "))
            if !response.isEmpty { lines.append("RESPONSE " + response) }
        }
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("TITLE " + quote(title))
        }
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: FactorialCubePlot.title)
    }
}
