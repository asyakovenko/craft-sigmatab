import SigmaCore

struct ParallelCoordinatesForm: Codable, Equatable {
    var axes: [String] = []
    var labels: String?
    var group: String?
    var mean = false
    var panels = Set<String>()
    var independent = false
    var scale = ParallelCoordinates.Scale.minmax
    var sort = false

    mutating func sanitize(for sheet: Worksheet) {
        let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
        let categories = Set(sheet.columns.filter { $0.kind != .dateSerial }.map(\.id))
        axes.removeAll { !numeric.contains($0) }
        if let group, !categories.contains(group) { self.group = nil }
        if let labels, !categories.contains(labels) { self.labels = nil }
        panels.formIntersection(categories)
    }

    func commands(columns: [Column]) throws -> [String] {
        let numericIDs = Set(columns.filter { $0.kind == .numeric }.map(\.id))
        guard axes.allSatisfy({ numericIDs.contains($0) }) else {
            throw SigmaError.invalid("Выбранные оси отсутствуют на листе или больше не числовые.")
        }
        guard axes.count >= 2 else {
            throw SigmaError.invalid("Выберите не менее двух числовых столбцов.")
        }
        let categories = columns.filter { $0.kind != .dateSerial }
        let categoryIDs = Set(categories.map(\.id))
        let effectiveMean = mean && group != nil
        var lines = ["PARPLOT " + axes.joined(separator: " ")]
        if let group {
            guard categoryIDs.contains(group) else {
                throw SigmaError.invalid("Столбец групп отсутствует на листе или имеет тип даты.")
            }
            lines.append((effectiveMean ? "MEAN " : "GROUP ") + group)
        }
        if !effectiveMean, let labels {
            guard categoryIDs.contains(labels) else {
                throw SigmaError.invalid("Столбец подписей строк отсутствует на листе или имеет тип даты.")
            }
            lines.append("RLABEL " + labels)
        }
        let panels = categories.filter { self.panels.contains($0.id) }.map(\.id)
        guard panels.count == self.panels.count else {
            throw SigmaError.invalid("Столбцы панелей отсутствуют на листе или имеют тип даты.")
        }
        if !panels.isEmpty {
            lines.append("MULTIPLE " + panels.joined(separator: " "))
            if panels.count > 1 && independent { lines.append("INDEPENDENT") }
        }
        if scale != .minmax {
            lines += ["SCALE 2", scale.rawValue]
            if sort { lines.append("SORT") }
        }
        return lines
    }
}
