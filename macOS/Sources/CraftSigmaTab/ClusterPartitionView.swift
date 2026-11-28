import SigmaCore
import SwiftUI

struct ClusterPartitionView: View {
    enum Table: String, Identifiable {
        case groups = "Итоговое разбиение"
        case centroids = "Центроиды"

        var id: Self { self }
    }

    let partition: ClusterPartition
    let table: Table
    let variablesAsMembers: Bool
    @State private var groupPage = 0
    @State private var centerColumnPage = 0
    @State private var centerDistancePage = 0

    private var groupPageCount: Int { (partition.clusters.count + 59) / 60 }
    private var visibleGroups: ArraySlice<ClusterPartition.Group> {
        partition.clusters.dropFirst(groupPage * 60).prefix(60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if groupPageCount > 1 {
                Stepper("Кластеры · страница \(groupPage + 1) из \(groupPageCount)",
                        value: $groupPage, in: 0...(groupPageCount - 1))
            }
            switch table {
            case .groups: groups
            case .centroids: centroids
            }
        }
    }

    private var groups: some View {
        let statistics = partition.grandCentroid != nil
        let headers = ["Кластер", variablesAsMembers ? "Переменных" : "Наблюдений"]
            + (statistics ? ["Сумма квадратов", "Среднее расстояние", "Макс. расстояние"] : [])
        return VStack(alignment: .leading, spacing: 12) {
            AnalysisResultsTable(header: headers, rows: visibleGroups.map { group in
                [String(group.id), String(group.members.count)]
                    + (statistics ? [group.sumOfSquares, group.averageDistance, group.maximumDistance].map { $0.map(number) ?? "—" } : [])
            })
            DisclosureGroup("Состав кластеров") {
                ForEach(visibleGroups) { group in
                    HStack(alignment: .firstTextBaseline) {
                        Text("Кластер \(group.id)").font(.callout.weight(.medium))
                        let labels = group.members.map { partition.labels[$0] }.joined(separator: ", ")
                        Text(labels).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private var centroids: some View {
        let columnSize = 12
        let variables = Array(partition.variables.indices.dropFirst(centerColumnPage * columnSize).prefix(columnSize))
        let distances = Array(partition.clusters.dropFirst(centerDistancePage * columnSize).prefix(columnSize))
        let variablePages = (partition.variables.count + columnSize - 1) / columnSize
        let distancePages = (partition.clusters.count + columnSize - 1) / columnSize
        return VStack(alignment: .leading, spacing: 14) {
            if variablePages > 1 {
                Stepper("Столбцы центроидов · страница \(centerColumnPage + 1) из \(variablePages)",
                        value: $centerColumnPage, in: 0...(variablePages - 1))
            }
            AnalysisResultsTable(header: ["Центроид"] + variables.map { partition.variables[$0] },
                                 rows: visibleGroups.compactMap { group in
                group.centroid.map { values in ["Кластер \(group.id)"] + variables.map { number(values[$0]) } }
            } + (partition.grandCentroid.map { center in [["Общий"] + variables.map { number(center[$0]) }] } ?? []))
            if partition.clusters.count > 1 {
                Text("Расстояния между центроидами").font(.headline)
                if distancePages > 1 {
                    Stepper("Столбцы расстояний · страница \(centerDistancePage + 1) из \(distancePages)",
                            value: $centerDistancePage, in: 0...(distancePages - 1))
                }
                AnalysisResultsTable(header: ["Кластер"] + distances.map { String($0.id) },
                                     rows: visibleGroups.map { left in
                    [String(left.id)] + distances.map { right in partition.centroidDistance(left, right).map(number) ?? "—" }
                })
            }
        }
    }

    private func number(_ value: Double) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...8))
        return value != 0 && abs(value) < 0.0001 ? value.formatted(format.notation(.scientific)) : value.formatted(format)
    }
}
