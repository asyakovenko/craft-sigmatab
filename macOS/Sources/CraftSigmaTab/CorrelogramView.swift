import SigmaCore
import SwiftUI

struct CorrelogramView: View {
    let plot: Correlogram

    private let cellWidth = 70.0
    private let cellHeight = 35.0
    private let rowLabelWidth = 100.0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let panel = plot.panel { Text(panel).font(.subheadline) }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    matrix
                    legend
                }
            }
        }
    }

    private var matrix: some View {
        let range = plot.colorRange
        return LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(plot.coefficients.indices, id: \.self) { row in
                HStack(spacing: 1) {
                    Text(plot.yLabels[row])
                        .lineLimit(2)
                        .frame(width: rowLabelWidth, alignment: .trailing)
                        .padding(.trailing, 4)
                    ForEach(plot.coefficients[row].indices, id: \.self) { column in
                        cell(row: row, column: column, range: range)
                    }
                }
                .frame(height: cellHeight)
            }
            HStack(alignment: .top, spacing: 1) {
                Color.clear.frame(width: rowLabelWidth + 4, height: 1)
                ForEach(plot.xLabels.indices, id: \.self) { index in
                    Text(plot.xLabels[index])
                        .lineLimit(2)
                        .frame(width: cellWidth)
                }
            }
            .padding(.top, 4)
        }
        .font(.caption)
        .frame(width: rowLabelWidth + 4 + Double(plot.xLabels.count) * (cellWidth + 1), alignment: .leading)
    }

    private func cell(row: Int, column: Int, range: ClosedRange<Double>) -> some View {
        let value = plot.coefficients[row][column]
        let fraction = value.map { ($0 - range.lowerBound) / (range.upperBound - range.lowerBound) } ?? 0.5
        let dark = switch plot.gradient {
        case .diverging: abs(fraction - 0.5) > 0.28
        case .ascending: fraction > 0.68
        case .descending: fraction < 0.32
        }
        let text = value?.formatted(.number.precision(.fractionLength(2))) ?? "—"
        let pair = "\(plot.yLabels[row]) × \(plot.xLabels[column])"
        return RoundedRectangle(cornerRadius: 3)
            .fill(value == nil ? Color.secondary.opacity(0.13) : plot.gradient.color(at: fraction))
            .frame(width: cellWidth, height: cellHeight)
            .overlay {
                if plot.showsValues {
                    Text(text).monospacedDigit().foregroundStyle(dark ? Color.white : Color(white: 0.11))
                }
            }
            .help("\(pair) · r = \(text)")
            .accessibilityLabel(pair)
            .accessibilityValue("r = \(text)")
    }

    private var legend: some View {
        let range = plot.colorRange
        return VStack(alignment: .leading, spacing: 6) {
            Text("Корреляция Пирсона").font(.caption).lineLimit(2)
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: plot.gradient.colors, startPoint: .bottom, endPoint: .top))
                    .frame(width: 12, height: 104)
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(Cell.number(range.upperBound).text)
                    Spacer()
                    Text(Cell.number((range.lowerBound + range.upperBound) / 2).text)
                    Spacer()
                    Text(Cell.number(range.lowerBound).text)
                }
                .frame(height: 104)
                .font(.caption.monospacedDigit())
            }
        }
        .frame(width: 85, alignment: .leading)
    }
}
