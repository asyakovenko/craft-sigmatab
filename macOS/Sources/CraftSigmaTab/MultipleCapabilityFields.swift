import SigmaCore
import SwiftUI

struct MultipleCapabilityFields: View {
    struct Form {
        var byGroup = false
        var measurements: Set<String> = []
        var groups: Set<String> = []
        var sizes = "5"
        var lower = "", upper = "", target = "", tolerance = ""
        var lowerBounds = "", upperBounds = ""
        var betweenWithin = false
        var estimator = NormalCapability.Estimator.automatic
        var scope = NormalCapability.Scope.both
        var transformation = NormalCapabilityFields.Transformation.none
        var lambda = "", criterion = ""
        var family = CapabilityDistribution.weibull
        var shape = "", threshold = ""
        var probability = false
        var separateScales = false
        var minimum = "", maximum = ""
        var percent = false
        var benchmark = false

        func run(on sheet: Worksheet, measurement: String?, nonnormal: Bool,
                 cancellation: () throws -> Void = {}) throws -> [AnalysisRun] {
            let columns = sheet.columns.filter { column in
                column.kind == .numeric && (byGroup ? column.id == measurement : measurements.contains(column.id))
            }
            guard !columns.isEmpty else { throw SigmaError.invalid("Выберите столбцы измерений.") }
            let command = nonnormal ? "MNCAPA" : "MCAPA"
            var clauses = [[command] + columns.map(\.id)]
            if byGroup {
                let groupIDs = sheet.columns.filter { groups.contains($0.id) && $0.id != measurement }.map(\.id)
                guard !groupIDs.isEmpty else { throw SigmaError.invalid("Выберите столбцы группировки.") }
                clauses.append(["BY"] + groupIDs)
            }
            let identifiers = Set(sheet.columns.map(\.id))
            func setting(_ key: String, _ raw: String) throws {
                let words = raw.split(whereSeparator: \.isWhitespace)
                guard !words.isEmpty else { return }
                let arguments = try words.map { word in
                    let field = String(word).uppercased()
                    if field == "*" || identifiers.contains(field) { return field }
                    guard let value = Double(field.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                        throw SigmaError.invalid("Для \(key) укажите числа или номера столбцов.")
                    }
                    return String(value)
                }
                clauses.append([key] + arguments)
            }
            try setting("LSPEC", lower)
            try setting("USPEC", upper)
            try setting("LBOUND", lowerBounds)
            try setting("UBOUND", upperBounds)
            try setting("TARGET", target)
            try setting("TOLER", tolerance)
            if separateScales { clauses.append(["DSCALING"]) }
            try setting("MINIMUM", minimum)
            try setting("MAXIMUM", maximum)
            if nonnormal {
                clauses.append([family.rawValue])
                try setting("SETS", shape)
                if family.shifted { try setting("SETTHRESHOLD", threshold) }
                if probability { clauses.append(["GPPLOT"]) }
            } else {
                try setting("SIZE", sizes)
                if betweenWithin { clauses.append(["BETWEEN"]) }
                if transformation != .johnson && estimator != .automatic { clauses.append([estimator.rawValue]) }
                if transformation != .johnson && scope != .both { clauses.append([scope == .within ? "WITHIN" : "OVERALL"]) }
                if transformation == .boxCox {
                    let count = clauses.count
                    try setting("BOXCOX", lambda)
                    if count == clauses.count { clauses.append(["BOXCOX"]) }
                }
                if transformation == .johnson {
                    clauses.append(["JOHNSON"])
                    try setting("PVALUE", criterion)
                }
                if probability { clauses.append(["GNORMAL"]) }
            }
            if percent { clauses.append(["PERCENT"]) }
            if benchmark { clauses.append(["ZBENCH"]) }
            let source = clauses.map { $0.joined(separator: " ") }.joined(separator: ";\n") + "."
            let result = try SessionCommands.execute(source, workbook: Workbook(name: sheet.name, sheets: [sheet]),
                                                     sheetID: sheet.id, cancellation: cancellation)
            if let issue = result.issue { throw SigmaError.invalid(issue) }
            return result.reports
        }
    }

    @Binding var form: Form
    var nonnormal: Bool

    var body: some View {
        if nonnormal {
            Picker("Распределение", selection: $form.family) {
                ForEach(CapabilityDistribution.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } else {
            TextField("Размеры или метки подгрупп", text: $form.sizes, prompt: Text("5 или C3"))
        }
        TextField("Нижний предел LSL", text: $form.lower, prompt: Text("13 или 13 14"))
        TextField("Верхний предел USL", text: $form.upper, prompt: Text("25 или 25 26"))
        Text("Одно значение применяется ко всем процессам. Значения по процессам разделяйте пробелами.")
            .font(.caption).foregroundStyle(.secondary)
        Toggle("Вероятностный график", isOn: $form.probability)
        DisclosureGroup("Шкала гистограмм") {
            Toggle("Отдельная шкала для каждого процесса", isOn: $form.separateScales)
            TextField("Минимум шкалы", text: $form.minimum, prompt: Text("Авто"))
            TextField("Максимум шкалы", text: $form.maximum, prompt: Text("Авто"))
        }
        DisclosureGroup("Параметры расчёта") {
            TextField("Цель", text: $form.target)
            TextField("Допуск в σ", text: $form.tolerance, prompt: Text("6"))
            TextField("LSL как граница", text: $form.lowerBounds, prompt: Text("0 или 1"))
            TextField("USL как граница", text: $form.upperBounds, prompt: Text("0 или 1"))
            if nonnormal {
                TextField("Фиксированная форма или масштаб", text: $form.shape)
                if form.family.shifted { TextField("Фиксированный порог", text: $form.threshold) }
            } else {
                Toggle("Учитывать вариацию между подгруппами", isOn: $form.betweenWithin)
                    .disabled(form.transformation == .johnson)
                Picker("Преобразование", selection: $form.transformation) {
                    ForEach(NormalCapabilityFields.Transformation.allCases.filter { !form.betweenWithin || $0 != .johnson },
                            id: \.self) { Text($0.rawValue).tag($0) }
                }
                if form.transformation == .boxCox { TextField("λ Бокса — Кокса", text: $form.lambda, prompt: Text("Оценить")) }
                if form.transformation == .johnson { TextField("Порог p Джонсона", text: $form.criterion) }
                if form.transformation != .johnson {
                    Picker("Оценка σ", selection: $form.estimator) {
                        ForEach(NormalCapability.Estimator.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Область оценки", selection: $form.scope) {
                        ForEach(NormalCapability.Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            Toggle("Показывать доли в процентах", isOn: $form.percent)
            Toggle("Индексы Z.Bench", isOn: $form.benchmark)
        }
    }
}
