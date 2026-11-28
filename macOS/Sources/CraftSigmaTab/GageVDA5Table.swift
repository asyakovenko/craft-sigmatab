import SigmaCore
import SwiftUI

struct GageVDA5Table: View {
    let result: GageVDA5.Result
    var referenceStudy = false
    var scrolls = true

    var body: some View {
        let labels: [GageVDA5.Source: String] = [
            .calibration: "Калибровка", .referenceRepeatability: "Повторяемость на эталоне",
            .resolution: "Разрешение", .objectRepeatability: "Повторяемость на деталях",
            .bias: "Смещение", .linearity: "Линейность", .other: "Другие факторы",
            .operators: "Операторы", .interaction: "Деталь × оператор"
        ]
        let rows = result.components.map { component in
            ["\(labels[component.source] ?? "") · \(component.source.rawValue)",
             number(component.uncertainty, digits: referenceStudy ? 10 : 5), number(component.percentOfTotal)]
        }
        let additional = (result.studyFactors ?? []).map {
            ["\($0.name) · u\($0.name)", number($0.uncertainty), number($0.percentOfTotal)]
        }
        VStack(alignment: .leading, spacing: 7) {
            Text("Неопределённость измерений · VDA 5").font(.headline)
            LabeledContent(referenceStudy ? "Измерительная система uMS" : "Измерительный процесс uMP",
                           value: number(result.processUncertainty, digits: referenceStudy ? 10 : 5))
            if let percent = result.tolerancePercent {
                LabeledContent(referenceStudy ? "Доля допуска %QMS" : "Доля допуска %QMP", value: "\(number(percent)) %")
            }
            AnalysisResultsTable(header: ["Источник", "Неопределённость", "% от общей"], rows: rows + additional, scrolls: scrolls)
        }
    }

    private func number(_ value: Double?, digits: Int = 5) -> String {
        value?.formatted(.number.precision(.fractionLength(0...digits))) ?? "—"
    }
}
