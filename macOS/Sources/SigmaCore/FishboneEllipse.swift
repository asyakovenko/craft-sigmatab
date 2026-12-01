import Foundation

extension Fishbone {
    public struct Ellipse: Equatable, Sendable {
        public enum Ink: Int, CaseIterable, Sendable {
            case black = 16, gray = 21, white = 23, red = 25, orange = 42, yellow = 44
            case teal = 65, blue = 74, purple = 84, green = 120
        }

        public let coordinates: [Double]
        public internal(set) var edge: Ink = .black
        public internal(set) var fill: Ink = .white
        public internal(set) var isFilled = false
        public internal(set) var lineType = 1
        public internal(set) var lineWidth = 1.0

        public init(coordinates: [Double], edge: Ink = .black, lineWidth: Double = 1) throws {
            guard coordinates.allSatisfy({ (0...1).contains($0) }), lineWidth.isFinite, lineWidth > 0 else {
                throw SigmaError.invalid("Для эллипса задайте координаты фигуры от 0 до 1 и положительную толщину линии.")
            }
            switch coordinates.count {
            case 4:
                let (x0, y0, x1, y1) = (coordinates[0], coordinates[1], coordinates[2], coordinates[3])
                guard x0 < x1, y0 < y1 else { throw SigmaError.invalid("Задайте разные углы эллипса.") }
                self.coordinates = [x0, y0, x1, y0, x1, y1, x0, y1]
            case 8:
                let x = coordinates[2] - coordinates[0], y = coordinates[3] - coordinates[1]
                let u = coordinates[6] - coordinates[0], v = coordinates[7] - coordinates[1]
                let determinant = x * v - y * u
                guard determinant > 1e-12,
                      abs(coordinates[4] - (coordinates[0] + x + u)) < 1e-8,
                      abs(coordinates[5] - (coordinates[1] + y + v)) < 1e-8,
                      abs(x * u + y * v) < 1e-8 else {
                    throw SigmaError.invalid("Задайте четыре угла прямоугольника против часовой стрелки.")
                }
                self.coordinates = coordinates
            default:
                throw SigmaError.invalid("ELLIPSE принимает 4 или 8 координат.")
            }
            self.edge = edge
            self.lineWidth = lineWidth
        }

        static let attributeNames = ["UNIT", "TYPE", "COLOR", "ETYPE", "ECOLOR", "ESIZE"]

        mutating func setAttribute(_ name: String, value: Double) throws {
            let invalid = SigmaError.invalid("Проверьте параметр эллипса \(name).")
            switch name {
            case "UNIT":
                guard value == 0 else { throw SigmaError.invalid("Для диаграммы Исикавы используйте UNIT 0.") }
            case "TYPE":
                guard value == 0 || value == 1 else { throw invalid }
                isFilled = value == 1
            case "ETYPE":
                guard let number = Int(exactly: value), (0...7).contains(number) else { throw invalid }
                lineType = number
            case "ECOLOR", "COLOR":
                guard let number = Int(exactly: value), let color = Ink(rawValue: number) else { throw invalid }
                if name == "ECOLOR" { edge = color }
                else { fill = color }
            case "ESIZE":
                guard value.isFinite, value > 0 else { throw invalid }
                lineWidth = value
            default:
                throw invalid
            }
        }

        public var commands: [String] {
            ["ELLIPSE " + coordinates.map { String($0) }.joined(separator: " "), "UNIT 0",
             "TYPE \(isFilled ? 1 : 0)", "COLOR \(fill.rawValue)", "ETYPE \(lineType)",
             "ECOLOR \(edge.rawValue)", "ESIZE \(lineWidth)"]
        }

        private static let tableTitle = "Эллипсы диаграммы Исикавы"
        private static let headers = ["X1", "Y1", "X2", "Y2", "X3", "Y3", "X4", "Y4",
                                      "Контур", "Заливка", "Сплошная", "Линия", "Толщина"]

        public static func isTable(_ table: MinitabProjectTable) -> Bool {
            table.title == tableTitle && table.headers == headers
        }

        static func table(_ ellipses: [Self]) -> MinitabProjectTable? {
            guard !ellipses.isEmpty else { return nil }
            return .init(section: nil, title: tableTitle, headers: headers, rows: ellipses.map { ellipse in
                let settings = [Double(ellipse.edge.rawValue), Double(ellipse.fill.rawValue),
                                ellipse.isFilled ? 1 : 0, Double(ellipse.lineType), ellipse.lineWidth]
                return (ellipse.coordinates + settings).map(Cell.number)
            })
        }

        static func read(_ table: MinitabProjectTable) -> [Self]? {
            guard isTable(table) else { return nil }
            var result: [Self] = []
            for row in table.rows {
                let numbers = row.compactMap(\.number)
                guard numbers.count == headers.count,
                      var ellipse = try? Self(coordinates: Array(numbers.prefix(8))) else { return nil }
                let style = ["ECOLOR", "COLOR", "TYPE", "ETYPE", "ESIZE"]
                do {
                    for (name, value) in zip(style, numbers.dropFirst(8)) {
                        try ellipse.setAttribute(name, value: value)
                    }
                } catch {
                    return nil
                }
                result.append(ellipse)
            }
            return result
        }
    }
}
