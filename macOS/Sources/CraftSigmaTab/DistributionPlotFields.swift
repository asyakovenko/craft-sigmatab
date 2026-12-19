import SigmaCore
import SwiftUI

struct DistributionPlotSettings: Codable, Equatable {
    var family: ContinuousDistribution = .normal
    var first = "0", second = "1", third = ""
    var valuesColumn = "", probabilitiesColumn = ""
    var countTrials = true
    var region: ProbabilityDistributionPlot.Region?
    var byX = true
    var lower = "", upper = ""

    mutating func selectFamily(_ family: ContinuousDistribution) {
        guard family != self.family else { return }
        self.family = family
        resetParameters(for: family)
    }

    mutating func resetParameters(for family: ContinuousDistribution) {
        first = String(family.defaults.first)
        second = String(family.defaults.second)
        switch family {
        case .triangular: third = "1"
        case .hypergeometric: third = "5"
        default: third = ""
        }
    }

    func commands(number: (String, String) throws -> Double) throws -> [String] {
        let parameters: [String]
        if family == .discrete {
            guard !valuesColumn.isEmpty, !probabilitiesColumn.isEmpty, valuesColumn != probabilitiesColumn else {
                throw SigmaError.invalid("Выберите разные столбцы значений и вероятностей.")
            }
            parameters = [valuesColumn, probabilitiesColumn]
        } else {
            let count = family.dplotParameterCount
            let labels = family.labels
            var values = [try number(first, labels.first)]
            if count.lowerBound > 1 || (count.upperBound > 1 && !second.isEmpty) {
                values.append(try number(second, labels.second ?? "Второй параметр"))
            }
            if count.lowerBound > 2 || (count.upperBound > 2 && !third.isEmpty) {
                values.append(try number(third, family.thirdLabel ?? "Третий параметр"))
            }
            parameters = values.map { String($0) }
        }
        var lines = ["DISTRIBUTION", ([family.rawValue] + parameters).joined(separator: " ")]
        if family.hasTrialCountMode { lines.append(countTrials ? "TOTAL" : "NONEVENT") }
        if let region {
            let inputLabel = byX ? "Значение X" : "Вероятность"
            var values = [try number(lower, inputLabel)]
            if region == .middle {
                let upperBound = try number(upper, "Вторая граница")
                // Saved dialogs store the upper cumulative probability; DPLOT takes the right tail.
                values.append(byX ? upperBound : 1 - upperBound)
            }
            lines += ["SHADE \(region.rawValue)", "SHTYPE \(byX ? 2 : 1)",
                      "SHVALUE " + values.map { String($0) }.joined(separator: " ")]
        }
        return lines
    }
}

struct DistributionPlotFields: View {
    @Binding var settings: DistributionPlotSettings
    let columns: [Column]

    var body: some View {
        Picker("Распределение", selection: Binding(get: { settings.family }, set: { family in
            settings.selectFamily(family)
        })) {
            ForEach(ContinuousDistribution.allCases, id: \.self) { distribution in
                Text(distribution.title).tag(distribution)
            }
        }
        if settings.family == .discrete {
            columnPicker("Столбец значений", selection: $settings.valuesColumn)
            columnPicker("Столбец вероятностей", selection: $settings.probabilitiesColumn)
        } else {
            parameterFields
        }
        if settings.family.hasTrialCountMode {
            Picker("Подсчёт", selection: $settings.countTrials) {
                Text("Все испытания").tag(true)
                Text("Неудачи").tag(false)
            }
        }
        Picker("Заштрихованная область", selection: $settings.region) {
            Text("Без заливки").tag(nil as ProbabilityDistributionPlot.Region?)
            ForEach(ProbabilityDistributionPlot.Region.allCases, id: \.self) { region in
                Text(region.title).tag(Optional(region))
            }
        }
        if let region = settings.region {
            Picker("Границы по", selection: $settings.byX) {
                Text("Значению X").tag(true)
                Text("Вероятности").tag(false)
            }
            let label = settings.byX ? "Значение X"
                : (region == .middle ? "Накопленная вероятность" : "Вероятность")
            field(region == .middle ? label + " 1" : label, text: $settings.lower)
            if region == .middle {
                field(label + " 2", text: $settings.upper)
            }
        }
    }

    private var parameterFields: some View {
        let family = settings.family
        let count = family.dplotParameterCount
        return Group {
            field(family.labels.first, text: $settings.first)
            if count.upperBound >= 2, let label = family.labels.second {
                field(label, text: $settings.second)
            }
            if count.upperBound == 3, let label = family.thirdLabel {
                field(label, text: $settings.third, hint: count.lowerBound == 2 ? "0" : "")
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, hint: String = "") -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout)
            TextField(label, text: text, prompt: Text(hint))
                .textFieldStyle(.roundedBorder)
        }
    }

    private func columnPicker(_ label: String, selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            Text("Выберите столбец").tag("")
            ForEach(columns, id: \.id) { column in Text("\(column.id) \(column.name)").tag(column.id) }
        }
    }
}
