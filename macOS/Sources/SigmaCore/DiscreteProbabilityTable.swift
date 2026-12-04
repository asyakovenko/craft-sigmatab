import Foundation

struct DiscreteProbabilityTable {
    private let points: [(value: Double, mass: Double, cumulative: Double)]

    init(values: Column, probabilities: Column, includeZeroMass: Bool = false, cancellation: () throws -> Void) throws {
        let count = values.dataRowCount
        guard values.kind == .numeric, probabilities.kind == .numeric, count == probabilities.dataRowCount,
              count <= values.values.count, count <= probabilities.values.count else {
            throw SigmaError.invalid("Выберите два числовых столбца одинаковой длины.")
        }
        var masses: [Double: Double] = [:]
        for row in 0..<count {
            if row.isMultiple(of: 1024) { try cancellation() }
            let value = values.values[row], probability = probabilities.values[row]
            if value == .missing && probability == .missing { continue }
            guard let x = value.number, x.isFinite, let p = probability.number, (0...1).contains(p) else {
                throw SigmaError.invalid("В строке \(row + 1) требуются значение и вероятность от 0 до 1.")
            }
            if p > 0 || includeZeroMass { masses[x, default: 0] += p }
        }
        var sum = 0.0, correction = 0.0
        var ordered = masses.sorted { $0.key < $1.key }.map { x, mass in
            let term = mass - correction
            let next = sum + term
            correction = (next - sum) - term
            sum = next
            return (value: x, mass: mass, cumulative: sum)
        }
        guard !ordered.isEmpty, abs(sum - 1) <= 1e-12 else {
            throw SigmaError.invalid("Сумма вероятностей должна быть равна 1.")
        }
        for index in ordered.indices {
            ordered[index].mass /= sum
            ordered[index].cumulative /= sum
        }
        points = ordered
    }

    var support: [Cell] { points.map { .number($0.value) } }
    var supportAndMasses: [(value: Double, mass: Double)] { points.map { ($0.value, $0.mass) } }

    private func firstIndex(where matches: (Double, Double) -> Bool) -> Int {
        var low = 0, high = points.count
        while low < high {
            let mid = low + (high - low) / 2
            if matches(points[mid].value, points[mid].cumulative) { high = mid } else { low = mid + 1 }
        }
        return low
    }

    func predecessor(of x: Double) -> Double? {
        let i = firstIndex { value, _ in value >= x }
        return i == 0 ? nil : points[i - 1].value
    }

    func calculate(_ operation: String, _ x: Double) -> Double {
        switch operation {
        case "PDF":
            let i = firstIndex { value, _ in value >= x }
            return i < points.count && points[i].value == x ? points[i].mass : 0
        case "CDF":
            let i = firstIndex { value, _ in value > x }
            return i == 0 ? 0 : points[i - 1].cumulative
        default:
            guard (0...1).contains(x) else { return .nan }
            if x == 1 { return points[points.count - 1].value }
            let i = firstIndex { _, cumulative in cumulative >= x }
            return points[i].value
        }
    }
}
