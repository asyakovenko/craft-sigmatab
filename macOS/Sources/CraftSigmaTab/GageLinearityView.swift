import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct GageLinearityFields: View {
    struct Form {
        var method = GageLinearity.Method.range
        var variation = "", title = "", gage = "", date = "", user = "", tolerance = "", notes = ""

        func options() throws -> GageLinearity.Options {
            var options = GageLinearity.Options()
            options.method = method
            let value = variation.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if !value.isEmpty {
                guard let number = Double(value), number.isFinite, number > 0 else {
                    throw SigmaError.invalid("Укажите положительную вариацию процесса.")
                }
                options.processVariation = number
            }
            options.graphTitle = title.isEmpty ? nil : title
            options.notes = ["GAGE": gage, "DATE": date, "USER": user, "GTOL": tolerance, "MISC": notes]
                .filter { !$0.value.isEmpty }
            return options
        }
    }

    @Binding var form: Form

    var body: some View {
        TextField("Вариация процесса · 6σ", text: $form.variation, prompt: Text("Не задана"))
        Picker("Оценка повторяемости", selection: $form.method) {
            ForEach(GageLinearity.Method.allCases, id: \.self) { method in
                Text(method.rawValue).tag(method)
            }
        }
        DisclosureGroup("Сведения об измерениях") {
            TextField("Название графика", text: $form.title)
            TextField("Средство измерения", text: $form.gage)
            TextField("Дата", text: $form.date)
            TextField("Автор", text: $form.user)
            TextField("Допуск прибора", text: $form.tolerance)
            TextField("Примечание", text: $form.notes)
        }
    }
}

struct GageLinearityView: View {
    let result: GageLinearity.Result
    let accent: Color
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Button("Сохранить PNG", action: save).frame(maxWidth: .infinity, alignment: .trailing)
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            GageLinearityReport(result: result, accent: accent)
        }
    }

    @MainActor static func render(_ result: GageLinearity.Result) throws -> Data {
        let content = VStack(alignment: .leading, spacing: 15) {
            Text(GageLinearity.title).font(.title.bold())
            GageLinearityReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: 800).background(.white).environment(\.colorScheme, .light)
        guard let image = SessionGraphFile.raster(content, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить отчёт о линейности и смещении.")
        }
        return image
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "GageLinearity.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct GageLinearityReport: View {
    let result: GageLinearity.Result
    let accent: Color
    var forExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Детали · \(result.partCount)   Измерения · \(result.overall.count)   Повторяемость · \(result.effectiveMethod.rawValue)")
                .font(.callout).foregroundStyle(.secondary)
            ForEach([("GAGE", "Средство измерения"), ("DATE", "Дата"), ("USER", "Автор"),
                     ("GTOL", "Допуск"), ("MISC", "Примечание")], id: \.0) { key, label in
                if let value = result.options.notes[key] { LabeledContent(label, value: value).font(.callout) }
            }
            if result.omittedRows > 0 {
                LabeledContent("Строки с пропусками", value: result.omittedRows.formatted()).font(.callout)
            }
            if result.effectiveMethod != result.options.method {
                Text("Размах применяется при одинаковом числе повторов от 2 до 15. Использовано стандартное отклонение.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            scatter
            if let regression = result.regression { linearity(regression) }
            else {
                Text("Для оценки линейности нужны три детали, разные эталоны и вариация смещения.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            biasTable
            if let bias = result.overall.percent { variation(bias: bias, linearity: result.regression?.linearityPercent) }
        }
    }

    private var scatter: some View {
        let plotLimit = 8_000
        let step = max(1, (result.overall.count + plotLimit - 1) / plotLimit)
        let curve = result.regression?.band ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text(result.options.graphTitle ?? "Смещение по эталонам").font(.headline)
            Chart {
                RuleMark(y: .value("Нулевое смещение", 0.0))
                    .lineStyle(.init(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary)
                ForEach(curve) { point in
                    AreaMark(x: .value("Эталон", point.id), yStart: .value("Ниже", point.lower),
                             yEnd: .value("Выше", point.upper))
                        .foregroundStyle(accent.opacity(0.16))
                    LineMark(x: .value("Эталон", point.id), y: .value("Оценка", point.fit))
                        .foregroundStyle(accent)
                }
                ForEach(result.references) { reference in
                    ForEach(Array(stride(from: 0, to: reference.observations.count, by: step)), id: \.self) { index in
                        PointMark(x: .value("Эталон", reference.id), y: .value("Смещение", reference.observations[index]))
                            .symbolSize(16).foregroundStyle(.secondary.opacity(0.72))
                    }
                    PointMark(x: .value("Эталон", reference.id), y: .value("Среднее смещение", reference.bias.estimate))
                        .symbol(.diamond).symbolSize(55).foregroundStyle(.orange)
                }
            }
            .chartXScale(domain: .automatic(includesZero: false), range: .plotDimension(padding: 15))
            .chartXAxis {
                if result.references.count <= 8 {
                    AxisMarks(values: result.references.map(\.id)) { value in
                        AxisGridLine()
                        AxisTick()
                        if let level = value.as(Double.self) {
                            AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled) {
                                Text(number(level)).fixedSize()
                            }
                        }
                    }
                } else {
                    AxisMarks(values: .automatic(desiredCount: 6))
                }
            }
            .chartXAxisLabel("Эталон")
            .chartYAxisLabel("Смещение")
            .frame(height: 250)
            HStack(spacing: 14) {
                Label("Измерения", systemImage: "circle.fill").foregroundStyle(.secondary)
                Label("Средние", systemImage: "diamond.fill").foregroundStyle(.orange)
                if !curve.isEmpty { Label("Линия и ДИ 95%", systemImage: "chart.line.uptrend.xyaxis").foregroundStyle(accent) }
            }
            .font(.caption)
            if step > 1 { Text("На графике показана выборка точек. Расчёт учитывает все измерения.").font(.caption) }
        }
        .padding(14).background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 12))
    }

    private func linearity(_ line: GageLinearity.Regression) -> some View {
        let coeff = [("Константа", line.intercept), ("Наклон", line.slope)]
        return VStack(alignment: .leading, spacing: 7) {
            Text("Линейность").font(.headline)
            AnalysisResultsTable(header: ["Член", "Коэффициент", "Ст. ошибка", "p-значение"], rows: coeff.map { label, value in
                [label, number(value.estimate), number(value.standardError), number(value.p)]
            }, scrolls: !forExport)
            Text("S  \(number(line.residualDeviation))   ·   R²  \(number(line.rSquared * 100))%")
                .font(.callout.monospacedDigit())
            if let value = line.linearity, let percent = line.linearityPercent {
                LabeledContent("Линейность", value: "\(number(value)) · \(number(percent))%").font(.callout)
            }
        }
    }

    private var biasTable: some View {
        let percent = result.options.processVariation != nil
        let intervals = result.regression?.atReferences ?? []
        let byReference = Dictionary(uniqueKeysWithValues: intervals.map { ($0.id, $0) })
        let header = ["Эталон", "N", "Смещение"] + (percent ? ["% смещения"] : []) + ["p-значение"]
            + (intervals.isEmpty ? [] : ["95% ДИ линии"])
        let values: [(String, GageLinearity.Bias, GageLinearity.Band?)] = [("В среднем", result.overall, nil)]
            + result.references.map { (number($0.id), $0.bias, byReference[$0.id]) }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Смещение").font(.headline)
            AnalysisResultsTable(header: header, rows: values.map { name, value, interval in
                let row = [name, value.count.formatted(), number(value.estimate)] + (percent ? [number(value.percent)] : []) + [number(value.p)]
                return intervals.isEmpty ? row : row + [interval.map { "\(number($0.lower)) – \(number($0.upper))" } ?? "—"]
            }, scrolls: !forExport)
        }
    }

    private func variation(bias: Double, linearity: Double?) -> some View {
        let rows = [("Смещение", bias)] + (linearity.map { [("Линейность", $0)] } ?? [])
        return VStack(alignment: .leading, spacing: 7) {
            Text(GageLinearity.variationTitle).font(.headline)
            Chart(rows, id: \.0) { label, value in
                BarMark(x: .value("Доля", value), y: .value("Показатель", label)).foregroundStyle(accent)
            }
            .chartXAxisLabel("%")
            .frame(height: 105)
        }
        .padding(14).background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 12))
    }

    private func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value != 0, abs(value) < 0.000001 { return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...5))) }
        return value.formatted(.number.precision(.fractionLength(0...8)))
    }
}
