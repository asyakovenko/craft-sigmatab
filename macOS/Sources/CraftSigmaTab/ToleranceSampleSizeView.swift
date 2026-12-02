import SigmaCore
import SwiftUI

struct ToleranceSampleSizeForm: Sendable {
    var findsSampleSize = true
    var coverages = "", sizes = ""
    var minimum = "", confidence = "", errorProbability = ""
    var side = ToleranceIntervals.Side.both

    func input() throws -> (ToleranceSampleSize.Request, ToleranceSampleSize.Options) {
        func number(_ text: String, default fallback: Double? = nil) throws -> Double {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if value.isEmpty, let fallback { return fallback }
            guard let parsed = Double(value), parsed.isFinite else {
                throw SigmaError.invalid("Проверьте числовые значения в форме.")
            }
            return parsed
        }
        var options = ToleranceSampleSize.Options()
        options.coverage = try number(minimum, default: 95) / 100
        options.confidence = try number(confidence, default: 95) / 100
        options.errorProbability = try number(errorProbability, default: 5) / 100
        options.side = side
        let entries = (findsSampleSize ? coverages : sizes)
            .split { $0.isWhitespace || $0 == ";" }.map(String.init)
        let values = try ToleranceSampleSize.expandList(entries) { try number($0) }
        if findsSampleSize { return (.maximumCoverages(values.map { $0 / 100 }), options) }
        let counts = values.compactMap(Int.init(exactly:))
        guard counts.count == values.count else { throw SigmaError.invalid("Размеры выборки должны быть целыми.") }
        return (.sampleSizes(counts), options)
    }
}

struct ToleranceSampleSizeView: View {
    let result: ToleranceSampleSize.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if result.options.sections.contains(.method) {
                AnalysisResultsTable(header: ["Мин. покрытие", "Уровень доверия", "Вероятность превышения", "Границы"],
                                     rows: [[percent(result.options.coverage), percent(result.options.confidence),
                                             percent(result.options.errorProbability), result.options.side.title]])
            }
            if result.options.sections.contains(.results) {
                let header = result.findsSampleSize ? "Макс. покрытие" : "Размер выборки"
                Text(result.findsSampleSize ? "Требуемые размеры выборки" : "Максимальное покрытие")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                AnalysisResultsTable(header: [header, "Нормальный", "Непараметрический", "Достигнутое доверие",
                                              "Вероятность превышения"],
                                     rows: result.rows.map { row in
                                         [result.findsSampleSize ? percent(row.input) : Int(row.input).formatted(.number.grouping(.never)),
                                          value(row.normal), value(row.nonparametric), percent(row.achievedConfidence, digits: 2),
                                          percent(row.achievedError, digits: 3)]
                                     })
                if result.rows.contains(where: { ($0.achievedConfidence ?? 1) < result.options.confidence }) {
                    Label("В некоторых строках достигнутое доверие ниже заданного.", systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if result.rows.contains(where: { $0.normal.sampleSize == nil || $0.nonparametric.sampleSize == nil }) {
                    Text("Требуемый размер для ячеек с прочерком превышает предел расчёта.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func value(_ row: ToleranceSampleSize.Estimate) -> String {
        if result.findsSampleSize { return row.sampleSize?.formatted(.number.grouping(.never)) ?? "—" }
        return percent(row.maximumCoverage)
    }

    private func percent(_ value: Double?, digits: Int = 4) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...digits))) ?? "—"
    }
}

struct ToleranceSampleSizeDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var form = ToleranceSampleSizeForm(minimum: "95", confidence: "95", errorProbability: "5")
    @State private var draft = ToleranceSampleSizeForm()
    @State private var sections = Set(ToleranceSampleSize.Section.allCases)
    @State private var draftSections = Set(ToleranceSampleSize.Section.allCases)
    @State private var detail: Detail?
    @State private var submitted = false
    @State private var issue: String?

    private enum Detail: String, Identifiable {
        case options = "Параметры", results = "Результаты"
        var id: Self { self }
    }

    var body: some View {
        Form {
            Picker("Рассчитать", selection: $form.findsSampleSize) {
                Text("Размеры выборки").tag(true)
                Text("Максимальное допустимое покрытие").tag(false)
            }
            TextField("Минимальное покрытие, %", text: $form.minimum)
            if form.findsSampleSize {
                TextField("Максимальные допустимые покрытия, %", text: $form.coverages)
            } else {
                TextField("Размеры выборки", text: $form.sizes)
            }
            HStack {
                Button("Параметры…") { draft = form; detail = .options }
                Button("Результаты…") { draftSections = sections; detail = .results }
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Link("Справка", destination: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/power-and-sample-size/how-to/sample-size/sample-size-for-tolerance-intervals/before-you-start/overview/")!)
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Выполнить", action: calculate).keyboardShortcut(.defaultAction)
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 490)
            .sheet(item: $detail) { item in
                Form {
                    if item == .options {
                        TextField("Уровень доверия, %", text: $draft.confidence)
                        TextField("Вероятность превышения, %", text: $draft.errorProbability)
                        Picker("Границы", selection: $draft.side) {
                            ForEach(ToleranceIntervals.Side.allCases) { Text($0.title).tag($0) }
                        }
                    } else {
                        ForEach(ToleranceSampleSize.Section.allCases, id: \.self) { section in
                            Toggle(section == .method ? "Метод" : "Результаты", isOn: Binding(
                                get: { draftSections.contains(section) },
                                set: { enabled in
                                    if enabled { draftSections.insert(section) } else { draftSections.remove(section) }
                                }))
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Отмена") { detail = nil }.keyboardShortcut(.cancelAction)
                        Button("OK") {
                            if item == .options { form = draft } else { sections = draftSections }
                            detail = nil
                        }.keyboardShortcut(.defaultAction)
                    }
                }.padding(18).frame(width: 390)
            }
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }

    private func calculate() {
        do {
            let (request, options) = try form.input()
            guard options.coverage > 0, options.coverage < 1, options.confidence > 0, options.confidence < 1 else {
                throw SigmaError.invalid("Покрытие и уровень доверия должны быть между 0 и 100%.")
            }
            func percentageArgument(_ fraction: Double) -> Double { fraction < 0.01 ? fraction : fraction * 100 }
            var lines = ["SSTI", "PPERCENT \(percentageArgument(options.coverage))", "CONFIDENCE \(percentageArgument(options.confidence))",
                         "MEPROB \(options.errorProbability)", "ITYPE \(options.side.rawValue)"]
            switch request {
            case .sampleSizes(let sizes): lines.append("SAMPLE " + sizes.map(String.init).joined(separator: " "))
            case .maximumCoverages(let coverages): lines.append("MPPERCENT " + coverages.map { String($0 * 100) }.joined(separator: " "))
            }
            lines.append("NODEFAULT")
            lines += ToleranceSampleSize.Section.allCases.filter(sections.contains).map(\.rawValue)
            issue = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: ToleranceSampleSize.title)
        } catch { issue = error.localizedDescription }
    }
}
