import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct TypeOneGageFields: View {
    enum Limit: String, CaseIterable {
        case width = "Ширина допуска"
        case lower = "Нижний предел"
        case upper = "Верхний предел"
    }

    struct Form {
        var reference = "", limitValue = ""
        var limit = Limit.width
        var percent = "", multiplier = "", resolution = ""
        var testBias = true
        var title = "", gage = "", date = "", user = "", notes = ""
        var showsVDA5 = false
        var calibration = "", linearity = "", other = ""
        var factorsColumnID: String?

        func options(columns: [Column]) throws -> TypeOneGage.Options {
            func number(_ raw: String, _ label: String) throws -> Double? {
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                if text.isEmpty { return nil }
                guard let value = Double(text), value.isFinite else {
                    throw SigmaError.invalid("Проверьте поле «\(label)».")
                }
                return value
            }
            guard let standard = try number(reference, "Эталон"), let value = try number(limitValue, limit.rawValue) else {
                throw SigmaError.invalid("Укажите эталон и допуск или предел спецификации.")
            }
            let tolerance: TypeOneGage.Tolerance = switch limit {
            case .width: .width(value)
            case .lower: .lower(value)
            case .upper: .upper(value)
            }
            var options = TypeOneGage.Options(reference: standard, tolerance: tolerance)
            options.tolerancePercent = try number(percent, "Доля допуска для Cg") ?? 20
            options.multiplier = try number(multiplier, "Множитель σ") ?? 6
            options.resolution = try number(resolution, "Разрешение прибора")
            options.testBias = testBias
            options.graphTitle = title.isEmpty ? nil : title
            options.notes = ["GAGE": gage, "DATE": date, "USER": user, "MISC": notes].filter { !$0.value.isEmpty }
            if showsVDA5 {
                var uncertainty = TypeOneGage.Uncertainty()
                uncertainty.calibration = try number(calibration, "Калибровка")
                uncertainty.linearity = try number(linearity, "Линейность")
                if let factorsColumnID {
                    guard let column = columns.first(where: { $0.id == factorsColumnID }) else {
                        throw SigmaError.invalid("Выберите столбец для uREST.")
                    }
                    uncertainty.otherFactors = try GageVDA5.factors(in: column)
                } else {
                    uncertainty.otherFactors = try other.split(whereSeparator: \.isWhitespace).compactMap {
                        try number(String($0), "Другие факторы")
                    }
                }
                options.vda5 = uncertainty
            }
            return options
        }
    }

    @Binding var form: Form
    let columns: [Column]

    var body: some View {
        TextField("Эталон", text: $form.reference)
        Picker("Спецификация", selection: $form.limit) {
            ForEach(Limit.allCases, id: \.self) { limit in Text(limit.rawValue).tag(limit) }
        }
        TextField(form.limit.rawValue, text: $form.limitValue)
        DisclosureGroup("Параметры исследования") {
            if form.limit == .width { TextField("Доля допуска для Cg, %", text: $form.percent, prompt: Text("20")) }
            TextField("Множитель σ", text: $form.multiplier, prompt: Text("6"))
            TextField("Разрешение прибора", text: $form.resolution)
            Toggle("Проверять смещение", isOn: $form.testBias)
            TextField("Название графика", text: $form.title)
        }
        DisclosureGroup("Сведения об измерениях") {
            TextField("Средство измерения", text: $form.gage)
            TextField("Дата", text: $form.date)
            TextField("Автор", text: $form.user)
            TextField("Примечание", text: $form.notes)
        }
        DisclosureGroup("Неопределённость измерений · VDA 5") {
            Toggle("Рассчитать показатели VDA 5", isOn: $form.showsVDA5)
            if form.showsVDA5 {
                TextField("Калибровка uCAL", text: $form.calibration)
                TextField("Линейность uLIN", text: $form.linearity)
                Picker("Другие факторы uREST", selection: $form.factorsColumnID) {
                    Text("Ввести значения").tag(String?.none)
                    ForEach(columns) { column in Text(column.name).tag(Optional(column.id)) }
                }
                if form.factorsColumnID == nil {
                    TextField("Значения через пробел", text: $form.other, prompt: Text("До 100 значений"))
                }
            }
        }
    }
}

struct TypeOneGageView: View {
    let result: TypeOneGage.Result
    let accent: Color
    @State private var page = 0
    @State private var issue: String?
    private static let pageSize = 100

    private var range: Range<Int> {
        let start = page * Self.pageSize
        return start..<min(start + Self.pageSize, result.values.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if result.values.count > Self.pageSize {
                    Button("Предыдущие", systemImage: "chevron.left") { page -= 1 }.disabled(page == 0)
                    Text("\(range.lowerBound + 1)–\(range.upperBound) из \(result.values.count)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button("Следующие", systemImage: "chevron.right") { page += 1 }
                        .disabled(range.upperBound == result.values.count)
                }
                Spacer()
                Button("Сохранить PNG", action: save)
            }
            if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
            TypeOneGageReport(result: result, range: range, accent: accent)
        }
    }

    @MainActor static func render(_ result: TypeOneGage.Result, range: Range<Int>? = nil) throws -> Data {
        let visible = range ?? 0..<min(pageSize, result.values.count)
        let figure = VStack(alignment: .leading, spacing: 16) {
            Text(TypeOneGage.title).font(.title.bold())
            TypeOneGageReport(result: result, range: visible, accent: .blue, forExport: true)
        }.padding(22).frame(width: 800).background(.white).environment(\.colorScheme, .light)
        guard let image = SessionGraphFile.raster(figure, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить отчёт об измерениях.")
        }
        return image
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "TypeOneGage.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result, range: range).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct TypeOneGageReport: View {
    let result: TypeOneGage.Result
    let range: Range<Int>
    let accent: Color
    var forExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            let notes = [("GAGE", "Средство измерения"), ("DATE", "Дата"), ("USER", "Автор"), ("MISC", "Примечание")]
            ForEach(notes, id: \.0) { key, label in
                if let text = result.options.notes[key] { LabeledContent(label, value: text).font(.callout) }
            }
            chart
            summary
            if let stats = result.capability { capability(stats) }
            if let vda5 = result.vda5 { GageVDA5Table(result: vda5, referenceStudy: true, scrolls: !forExport) }
        }
    }

    private var chart: some View {
        let title = result.options.graphTitle ?? "Последовательность измерений"
        let options = result.options
        let limits = [result.lowerLine, result.upperLine]
        let visible = result.values[range].compactMap { $0 } + limits + [options.reference]
        let minimum = visible.min() ?? options.reference
        let maximum = visible.max() ?? options.reference
        let padding = maximum > minimum ? maximum * 0.08 - minimum * 0.08 : max(abs(minimum) * 0.05, 0.000001)
        let domain = max(-Double.greatestFiniteMagnitude, minimum - padding)
            ... min(Double.greatestFiniteMagnitude, maximum + padding)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Chart {
                ForEach(range, id: \.self) { index in
                    if let value = result.values[index] {
                        LineMark(x: .value("Измерение", index + 1), y: .value("Показание", value))
                            .foregroundStyle(accent)
                        PointMark(x: .value("Измерение", index + 1), y: .value("Показание", value))
                            .symbolSize(21)
                            .foregroundStyle(value < result.lowerLine || value > result.upperLine ? .orange : accent)
                    }
                }
                RuleMark(y: .value("Эталон", options.reference))
                    .foregroundStyle(.teal)
                ForEach(Array(Set(limits)).sorted(), id: \.self) { value in
                    RuleMark(y: .value("Граница", value))
                        .foregroundStyle(.orange).lineStyle(.init(lineWidth: 1, dash: [5, 3]))
                }
            }
            .chartYScale(domain: domain)
            .chartXScale(domain: range.lowerBound ... range.upperBound + 1)
            .chartXAxisLabel("Номер измерения")
            .chartYAxisLabel(result.column)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { tick in
                    AxisGridLine()
                    AxisValueLabel { if let value = tick.as(Double.self) { Text(number(value)) } }
                }
            }
            .frame(height: 242)
            HStack(spacing: 13) {
                Label("Эталон  \(number(options.reference))", systemImage: "minus").foregroundStyle(.teal)
                Label("Границы  \(number(result.lowerLine)) · \(number(result.upperLine))",
                      systemImage: "line.3.horizontal").foregroundStyle(.orange)
            }
            .font(.caption.monospacedDigit())
        }
        .padding(14).background(.quaternary.opacity(0.30), in: RoundedRectangle(cornerRadius: 12))
    }

    private var summary: some View {
        let label: String = switch result.options.tolerance {
        case .width: "Ширина допуска"
        case .lower: "Нижний предел LSL"
        case .upper: "Верхний предел USL"
        }
        var rows = [
            ["Число измерений", result.count.formatted()],
            [label, number(result.options.tolerance.value)],
            ["Среднее", number(result.mean)],
            ["Стандартное отклонение", number(result.standardDeviation)],
            ["Вариация исследования", number(result.studyVariation)],
            ["Смещение", number(result.bias)]
        ]
        if result.values.count > result.count { rows.append(["Пропуски", (result.values.count - result.count).formatted()]) }
        if let test = result.biasTest {
            rows += [["t", number(test.statistic)], ["p-значение для смещения", number(test.probability)]]
        }
        if let resolution = result.options.resolution { rows.append(["Разрешение прибора", number(resolution)]) }
        if let percent = result.resolutionPercent {
            let relation = abs(percent - 5) <= 8 * Double(5).ulp ? "равно" : percent < 5 ? "меньше" : "больше"
            rows.append(["Разрешение относительно допуска", "\(number(percent))% · \(relation) 5%"])
        }
        return table("Измерения и смещение", rows)
    }

    private func capability(_ value: TypeOneGage.Capability) -> some View {
        table("Пригодность измерительного прибора", [
            ["Cg", number(value.cg)], ["Cgk", number(value.cgk)],
            ["%Var · повторяемость", number(value.repeatabilityPercent)],
            ["%Var · повторяемость и смещение", number(value.repeatabilityAndBiasPercent)]
        ])
    }

    private func table(_ title: String, _ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            AnalysisResultsTable(header: ["Показатель", "Значение"], rows: rows, scrolls: !forExport)
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(0...9))) ?? "—"
    }
}
