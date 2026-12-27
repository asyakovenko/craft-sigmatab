import Foundation

public struct NonparametricFits: Codable, Equatable, Sendable {
    public let fitted: [Double?]
    public let residuals: [Double?]

    init(response: [Double?], fitted: [Double?], origin: Double) throws {
        self.fitted = fitted.map { $0.map { origin + $0 } }
        residuals = zip(response, fitted).map { observation, fit in
            guard let observation, let fit else { return nil }
            return (observation - origin) - fit
        }
        guard self.fitted.compactMap({ $0 }).allSatisfy(\.isFinite),
              residuals.compactMap({ $0 }).allSatisfy(\.isFinite) else { throw Statistics.rangeError }
    }

    public func worksheetColumns() -> [Column] {
        [
            Column(id: "C1", name: "Строка", kind: .numeric,
                   values: fitted.indices.map { .number(Double($0 + 1)) }),
            Column(id: "C2", name: "FITS1", kind: .numeric, values: fitted.map { $0.map(Cell.number) ?? .missing }),
            Column(id: "C3", name: "RESI1", kind: .numeric, values: residuals.map { $0.map(Cell.number) ?? .missing })
        ]
    }
}
