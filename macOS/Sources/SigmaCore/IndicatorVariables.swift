import Foundation

public extension Column {
    func indicatorLevels() throws -> [Cell] {
        var found = Set<Cell>()
        for cell in values where cell != .missing && cell != .text("") {
            found.insert(cell)
            guard found.count <= 100 else { throw SigmaError.invalid("Для индикаторов допустимо не более 100 категорий.") }
        }
        guard !found.isEmpty else { throw SigmaError.invalid("В столбце нет значений для создания индикаторов.") }
        let ordered = (levelOrder ?? []).filter { found.remove($0) != nil }
        return ordered + found.sorted(by: Cell.levelPrecedes)
    }
}
