import SigmaCore
import SwiftUI

struct ScreeningEffectsView: View {
    let result: ScreeningEffects
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text("α = \(result.alpha.formatted(.number.precision(.significantDigits(1...5))))")
                    .monospacedDigit()
                if result.graphs.contains(.pareto) {
                    Text("Порог \(result.margin.formatted(.number.precision(.significantDigits(1...5))))")
                        .monospacedDigit()
                }
                if result.effects.contains(where: { $0.includedInModel == false }) {
                    Label("Члены вне модели", systemImage: "square.fill").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            FactorialPlots(graphs: result.graphs, effects: result.effects, margin: result.margin, pseudoSE: nil,
                           standardized: true, residualPoints: [], residualTitle: "", runOrder: nil,
                           fittedLabel: "", tint: tint, screeningAlpha: result.alpha)
            DisclosureGroup("Обозначения факторов") {
                FactorialReportTable(headers: ["Обозначение", "Фактор"], rows: zip(result.factorLabels, result.factors).map { [$0, $1] })
            }
        }
    }
}
