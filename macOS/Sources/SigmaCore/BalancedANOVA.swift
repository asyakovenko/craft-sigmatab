import Foundation

public enum BalancedANOVA {
    public static let title = "Сбалансированный дисперсионный анализ"
    static let tableTitle = "Дисперсионный анализ"

    private struct Group {
        var n = 0
        var sum = 0.0
        var mean: Double { sum / Double(n) }
        mutating func add(_ value: Double) {
            n += 1
            sum += value
        }
    }

    private struct Term {
        var mask: Int
        var indices: [Int]
        var name: String
        var random: Bool
        var groups = [[Cell]: Group]()
        var effects = [[Cell]: Double]()
        var df = 0
        var ss = 0.0
        var ms: Double { ss / Double(df) }
    }

    struct Result {
        var run: AnalysisRun
        let fits: [Double?]
        let residuals: [Double?]
        let exactDenominators: [Int: Int]
    }

    static func analyze(_ response: Column, factors: [Column], model: ExpandedGage.Model, random: Set<String>,
                        restricted: Bool, ems: Bool, testsByTerm: [Int: [Int: Double]], sheet: Worksheet, cancellation: () throws -> Void) throws -> Result {
        guard response.kind == .numeric, (1...9).contains(factors.count),
              !factors.contains(where: { $0.id == response.id }), random.isSubset(of: Set(factors.map(\.id))) else {
            throw SigmaError.invalid("Укажите числовой отклик и от одного до девяти факторов модели ANOVA.")
        }
        let ids = Dictionary(uniqueKeysWithValues: factors.enumerated().map { ($0.element.id, $0.offset) })
        func mask(_ names: [String]) throws -> Int {
            try names.reduce(0) { bits, name in
                guard let i = ids[name] else { throw SigmaError.invalid("В модели отсутствует главный эффект фактора.") }
                return bits | (1 << i)
            }
        }
        let indices = Array(factors.indices)
        func members(_ bits: Int) -> [Int] { indices.filter { bits & (1 << $0) != 0 } }
        var parents = Array(repeating: 0, count: factors.count)
        for nest in model.nesting {
            guard let i = ids[nest.predictorID] else { throw SigmaError.invalid("Неизвестный вложенный фактор.") }
            parents[i] = try mask(nest.parentIDs)
        }
        for _ in indices {
            for i in indices { for p in members(parents[i]) { parents[i] |= parents[p] } }
        }
        guard indices.allSatisfy({ parents[$0] & (1 << $0) == 0 }) else { throw SigmaError.invalid("Циклическая вложенность факторов.") }
        let declaredRandom = try mask(Array(random))
        let randomMask = indices.reduce(declaredRandom) { parents[$1] & declaredRandom != 0 ? $0 | (1 << $1) : $0 }
        var terms = try model.terms.map { spec -> Term in
            let direct = try mask(spec.predictorIDs)
            let ancestors = members(direct).reduce(0) { $0 | parents[$1] }
            let bits = direct | ancestors
            let label = spec.predictorIDs.compactMap { ids[$0].map { factors[$0].name } }.joined(separator: "*")
            let suffix = ancestors == 0 ? "" : "(" + members(ancestors).map { factors[$0].name }.joined(separator: " ") + ")"
            return Term(mask: bits, indices: members(bits), name: label + suffix, random: bits & randomMask != 0)
        }
        let masks = Set(terms.map(\.mask))
        guard masks.count == terms.count else { throw SigmaError.invalid("В модели повторяется член ANOVA.") }
        for term in terms {
            for i in term.indices {
                let subset = term.mask ^ (1 << i)
                if subset != 0, members(subset).allSatisfy({ parents[$0] & subset == parents[$0] }), !masks.contains(subset) {
                    throw SigmaError.invalid("В модели отсутствует член более низкого порядка для «\(term.name)».")
                }
            }
        }
        let order = terms.indices.sorted { terms[$0].indices.count < terms[$1].indices.count }
        var groups = [[Cell]: Group](), grand = Group()
        var origin = 0.0
        var observations = [(row: Int, key: [Cell], y: Double)]()
        for row in response.values.indices {
            if row.isMultiple(of: 512) { try cancellation() }
            guard let y = response.values[row].number, y.isFinite else { continue }
            let key = factors.map { row < $0.values.count ? $0.values[row] : .missing }
            guard !key.contains(.missing) else { continue }
            // Keep the common offset out of the effects and residuals.
            if grand.n == 0 { origin = y }
            let centered = y - origin
            groups[key, default: Group()].add(centered)
            grand.add(centered)
            observations.append((row, key, centered))
        }
        guard grand.n > 0 else { throw SigmaError.invalid("Нет совместных наблюдений.") }
        var expectedCells = 1, levelCounts = [Int]()
        let balanceError = SigmaError.invalid("Для многофакторной ANOVA нужен полный сбалансированный план.")
        for i in indices {
            let ancestors = members(parents[i])
            var children = [[Cell]: Set<Cell>]()
            for key in groups.keys { children[ancestors.map { key[$0] }, default: []].insert(key[i]) }
            guard let count = children.values.first?.count, count > 1 else { throw SigmaError.invalid("Фактор должен иметь минимум два уровня.") }
            guard children.values.allSatisfy({ $0.count == count }), expectedCells <= groups.count / count else { throw balanceError }
            expectedCells *= count
            levelCounts.append(count)
        }
        guard factors.count == 1 || (expectedCells == groups.count && Set(groups.values.map(\.n)).count == 1) else { throw balanceError }
        // With all interactions present, fitted values are the cell means.
        let full = masks.contains((1 << factors.count) - 1)
        var fitted = full ? observations.map { groups[$0.key]!.mean }
                          : Array(repeating: grand.mean, count: observations.count)
        for i in order {
            try cancellation()
            let dims = terms[i].indices, bits = terms[i].mask
            let lower = order.filter { $0 != i && terms[$0].mask & bits == terms[$0].mask }
            var cells = [[Cell]: Group]()
            for o in observations { cells[dims.map { o.key[$0] }, default: Group()].add(o.y) }
            let df = cells.count - 1 - lower.reduce(0) { $0 + terms[$1].df }
            guard df > 0 else { throw balanceError }
            let projections = lower.map { j in terms[j].indices.compactMap { dims.firstIndex(of: $0) } }
            var effects = [[Cell]: Double](), ss = 0.0
            for (key, cell) in cells {
                var effect = cell.mean - grand.mean
                for (j, projection) in zip(lower, projections) { effect -= terms[j].effects[projection.map { key[$0] }]! }
                effects[key] = effect
                ss += Double(cell.n) * effect * effect
            }
            if !full {
                for (j, o) in observations.enumerated() { fitted[j] += effects[dims.map { o.key[$0] }]! }
            }
            terms[i].df = df; terms[i].groups = cells; terms[i].effects = effects; terms[i].ss = ss
        }
        let errorDF = grand.n - 1 - terms.reduce(0) { $0 + $1.df }
        guard errorDF > 0 else { throw SigmaError.invalid("Для проверки эффектов нужны остаточные степени свободы.") }
        var fits = [Double?](repeating: nil, count: sheet.rowCount), residuals = fits
        var errorSS = 0.0, totalSS = 0.0
        for (j, o) in observations.enumerated() {
            let residual = o.y - fitted[j]
            fits[o.row] = origin + fitted[j]; residuals[o.row] = residual
            errorSS += residual * residual
            totalSS += (o.y - grand.mean) * (o.y - grand.mean)
        }
        guard totalSS.isFinite, errorSS.isFinite, terms.allSatisfy({ $0.ss.isFinite }) else { throw Statistics.rangeError }
        let mse = errorSS / Double(errorDF), n = Double(grand.n)
        let randomOrder = order.filter { terms[$0].random }
        func includes(_ i: Int, _ j: Int) -> Bool {
            let a = terms[i].mask, b = terms[j].mask
            return a & b == a && (!restricted || (b & ~a & ~randomMask) == 0)
        }
        var components = [Int: Double]()
        func multiplier(_ i: Int) -> Double {
            if factors.count == 1 {
                let sum = groups.values.reduce(0.0) { $0 + pow(Double($1.n), 2) }
                return (n - sum / n) / Double(terms[i].df)
            }
            return n / Double(terms[i].groups.count)
        }
        for i in randomOrder.reversed() {
            let higher = components.filter { includes(i, $0.key) }.reduce(0.0) { $0 + multiplier($1.key) * $1.value }
            components[i] = (terms[i].ms - mse - higher) / multiplier(i)
        }
        var tests = [[Cell]](), expected = [[Cell]](), synthetic = [[Cell]]()
        var exactDenominators = [Int: Int]()
        let errorIndex = terms.count
        for i in terms.indices {
            try cancellation()
            let t = terms[i]
            var weights = [Int: Double]()
            for j in randomOrder where j != i && includes(i, j) {
                let w = 1.0 - weights.filter { includes($0.key, j) }.values.reduce(0, +)
                if w != 0 { weights[j] = w }
            }
            let wError = 1 - weights.values.reduce(0, +)
            if wError != 0 { weights[errorIndex] = wError }
            if weights.count == 1, let (index, value) = weights.first, value == 1 { exactDenominators[i] = index }
            if let custom = testsByTerm[i] { weights = custom }
            var denominator = 0.0, variance = 0.0
            let parts = weights.keys.sorted().map { j -> String in
                let w = weights[j]!
                let contribution = Double(w) * (j == errorIndex ? mse : terms[j].ms)
                denominator += contribution
                variance += contribution * contribution / Double(j == errorIndex ? errorDF : terms[j].df)
                let factor = abs(w) == 1 ? "" : Cell.number(abs(w)).text + "×"
                return (w < 0 ? "−" : "+") + factor + (j == errorIndex ? "Ошибка" : terms[j].name)
            }
            let formula = parts.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "+"))
            let exact = weights.count == 1 && weights.values.first == 1
            let df = exact ? Double(weights[errorIndex] != nil ? errorDF : terms[weights.keys.first!].df)
                : (variance > 0 ? denominator * denominator / variance : 0)
            var f = Cell.missing, p = Cell.missing
            if denominator > 0, df > 0 {
                let ratio = t.ms / denominator
                if ratio.isFinite {
                    f = .number(ratio)
                    p = .number(try Statistics.fSurvival(ratio, numeratorDF: Double(t.df), denominatorDF: df))
                } else { p = .number(0) }
            } else if denominator == 0 && t.ms > 0 { p = .number(0) }
            tests.append([.text(t.name), .number(Double(t.df)), .number(t.ss), .number(t.ms), f, p, .text(exact ? "" : "≈")])
            if ems {
                var pieces = ["σ²(Ошибка)"]
                for j in randomOrder where includes(i,j) { pieces.append("\(Cell.number(multiplier(j)).text)σ²(\(terms[j].name))") }
                if !t.random { pieces.append("Q(" + terms.filter { !$0.random && $0.mask & t.mask == t.mask }.map(\.name).joined(separator: ", ") + ")") }
                expected.append([.text(t.name), components[i].map(Cell.number) ?? .missing, .text(formula), .text(pieces.joined(separator: " + "))])
                if !exact { synthetic.append([.text(t.name), .number(df), .number(denominator), .text(formula)]) }
            }
        }
        tests.append([.text("Ошибка"), .number(Double(errorDF)), .number(errorSS), .number(mse), .missing, .missing, .missing])
        tests.append([.text("Всего"), .number(n - 1), .number(totalSS), .missing, .missing, .missing, .missing])
        var tables = [MinitabProjectTable(section: nil, title: "Факторы", headers: ["Фактор", "Тип", "Число уровней", "Уровни"], rows: indices.map { i in
            let levels = HeatmapAnalysis.orderedLevels(Set(groups.keys.map { $0[i] }), in: factors[i])
            return [.text(factors[i].name), .text((parents[i] | (1 << i)) & randomMask == 0 ? "Фиксированный" : "Случайный"),
                    .number(Double(levelCounts[i])), .text(levels.map(\.text).joined(separator: ", "))]
        })]
        tables.append(.init(section: nil, title: tableTitle, headers: ["Источник", "DF", "SS", "MS", "F", "P", "Прибл."], rows: tests))
        tables.append(.init(section: nil, title: "Сводка модели", headers: ["S", "R², %", "R² (скорр.), %"], rows: [
            [.number(sqrt(mse)), totalSS > 0 ? .number(100 * (1 - errorSS / totalSS)) : .missing,
             totalSS > 0 ? .number(100 * (1 - mse / (totalSS / (n - 1)))) : .missing]
        ]))
        if ems {
            expected.append([.text("Ошибка"), .number(mse), .missing, .text("σ²(Ошибка)")])
            tables.append(.init(section: nil, title: "Ожидаемые средние квадраты", headers: ["Источник", "Компонента дисперсии", "Знаменатель", "E(MS)"], rows: expected))
            if !synthetic.isEmpty { tables.append(.init(section: nil, title: "Составные знаменатели F", headers: ["Источник", "DF", "MS", "Состав знаменателя"], rows: synthetic)) }
        }
        for i in terms.indices where model.partVariation.contains(where: { Set($0.predictorIDs) == Set(model.terms[i].predictorIDs) }) {
            let t = terms[i]
            let orders = t.indices.map { j in
                Dictionary(uniqueKeysWithValues: HeatmapAnalysis.orderedLevels(Set(groups.keys.map { $0[j] }), in: factors[j]).enumerated().map { ($0.element, $0.offset) })
            }
            let keys = t.groups.keys.sorted { a, b in
                for k in a.indices where a[k] != b[k] { return orders[k][a[k]]! < orders[k][b[k]]! }
                return false
            }
            tables.append(.init(section: nil, title: "Средние для " + t.name, headers: t.indices.map { factors[$0].name } + ["N", response.name],
                                rows: keys.map { key in let group = t.groups[key]!; return key + [.number(Double(group.n)), .number(origin + group.mean)] }))
        }
        var run = AnalysisRun(title: title + " для " + response.name, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: ([response] + factors).map(\.name), metrics: [])
        run.minitabTables = tables
        run.minitabSourceColumns = ([response] + factors).map(\.id)
        return Result(run: run, fits: fits, residuals: residuals, exactDenominators: exactDenominators)
    }
}

extension BalancedANOVA {
    static func testDenominators(_ clauses: [[SessionSyntax.Token]], in sheet: Worksheet, model: ExpandedGage.Model) throws -> [Int: [Int: Double]] {
        let error = SigmaError.invalid("Для TEST укажите члены модели, косую черту и линейную комбинацию средних квадратов.")
        let indices = Dictionary(uniqueKeysWithValues: model.terms.enumerated().map { (Set($0.element.predictorIDs), $0.offset) })
        let parents = Dictionary(uniqueKeysWithValues: model.nesting.map { ($0.predictorID, Set($0.parentIDs)) })
        func terms(_ tokens: [SessionSyntax.Token]) throws -> [Int] {
            var parser = ExpandedGageFormula(tokens: tokens, sheet: sheet)
            return try parser.read().map { term in
                guard let index = indices[term.key], term.parents == Set(term.factors.flatMap { parents[$0] ?? [] }) else { throw error }
                return index
            }
        }
        var tests = [Int: [Int: Double]]()
        for clause in clauses {
            // TEST is shared with other commands. Tokenize its model operators locally.
            let text = clause.map(\.text).joined(separator: " ")
            let pieces = Array(try SessionSyntax.read("TEST \(text)"[...], number: 1, modelOperators: "*()+/-").tokens.dropFirst())
            guard let split = pieces.firstIndex(where: { !$0.quoted && $0.value == "/" }), split > 0 else { throw error }
            let numerators = try terms(Array(pieces[..<split]))
            var weights = [Int: Double](), pos = split + 1
            while pos < pieces.count {
                var coefficient = 1.0
                if !pieces[pos].quoted && ["+", "-"].contains(pieces[pos].value) {
                    if pieces[pos].value == "-" { coefficient = -1 }
                    pos += 1
                }
                guard pos < pieces.count else { throw error }
                if let number = pieces[pos].number {
                    guard number.isFinite, pos + 1 < pieces.count, !pieces[pos+1].quoted, pieces[pos+1].value == "*" else { throw error }
                    coefficient *= number
                    pos += 2
                }
                let start = pos
                while pos < pieces.count && (pieces[pos].quoted || !["+", "-"].contains(pieces[pos].value)) { pos += 1 }
                guard start < pos else { throw error }
                let args = Array(pieces[start..<pos])
                let index: Int
                if args.count == 1 && !args[0].quoted && args[0].value.uppercased() == "ERROR" { index = model.terms.count }
                else {
                    let parsed = try terms(args)
                    guard parsed.count == 1 else { throw error }
                    index = parsed[0]
                }
                weights[index, default: 0] += coefficient
            }
            weights = weights.filter { $0.value != 0 }
            guard !weights.isEmpty, !numerators.isEmpty else { throw error }
            for index in numerators { tests[index] = weights }
        }
        return tests
    }

    public static let residualSection = "ANOVA · Графики остатков"
    private static let orderAxisPrefix = "ORDERAXIS="
    private static let rankAxisMarker = "ORDERAXIS=rank"

    static func addResiduals(fits: [Double?], residuals: [Double?], response: String? = nil, to run: inout AnalysisRun,
                             plots: Set<MovingAverage.ResidualPlot>, variables: [Column], fourPack: Bool = false,
                             orderRanks: [Cell]? = nil) throws {
        let count = fits.count
        let orderAxis = orderRanks.map { Column(id: "", name: "Порядок наблюдений", kind: .numeric, values: $0) }
        let columns = variables + [orderAxis].compactMap { $0 }
        let width = columns.count + 2
        guard count > 0, count == residuals.count, width <= 2048, count <= WorkbookReading.maxCells / width else {
            throw Statistics.rangeError
        }
        let rows: [[Cell]] = (0..<count).map { i in
            [fits[i].map(Cell.number) ?? .missing, residuals[i].map(Cell.number) ?? .missing]
                + columns.map { i < $0.values.count ? $0.values[i] : .missing }
        }
        var options = plots.map(\.rawValue).sorted()
        if fourPack { options.append("GFOURPACK") }
        if orderAxis != nil { options.append(rankAxisMarker) }
        run.minitabTables?.append(.init(section: residualSection, title: options.joined(separator: " "),
                                        headers: [response ?? "Подогнанные значения", "Остатки"] + columns.map(\.name), rows: rows))
    }

    public struct ResidualReport: Sendable {
        public let diagnostics: MovingAverage.Diagnostics
        public let fits: [Double?]
        public let residuals: [Double?]
        public let fourPack: Bool
        public let orderAxis: Column?
        public let connectsOrder: Bool
    }

    public static func residualPlots(_ table: MinitabProjectTable) -> (MovingAverage.Diagnostics, [Double?], [Double?])? {
        residualReport(table).map { ($0.diagnostics, $0.fits, $0.residuals) }
    }

    public static func residualReport(_ table: MinitabProjectTable) -> ResidualReport? {
        guard table.section == residualSection, table.headers.count >= 2, !table.rows.isEmpty,
              table.rows.allSatisfy({ $0.count == table.headers.count }) else { return nil }
        let fits = table.rows.map { $0[0].number }, residuals = table.rows.map { $0[1].number }
        let options = (table.title ?? "").split(separator: " ")
        let plots = Set(options.compactMap { MovingAverage.ResidualPlot(rawValue: String($0)) })
        let fourPack = options.contains("GFOURPACK") && plots.count == MovingAverage.ResidualPlot.allCases.count
        var orderAxis: Column?
        var connectsOrder = false
        var dataColumns = table.headers.indices.dropFirst(2)
        if let marker = options.first(where: { $0.hasPrefix(orderAxisPrefix) }),
           plots.contains(.order), (fourPack || marker == rankAxisMarker),
           let last = dataColumns.last {
            let format = Column.DateDisplay(rawValue: String(marker.dropFirst(orderAxisPrefix.count)))
            if format != nil || marker == orderAxisPrefix + "numeric" || marker == rankAxisMarker {
                let kind: Column.Kind = format == nil ? .numeric : .dateSerial
                let values = table.rows.map { $0[last] }
                guard values.allSatisfy({ $0 == .missing || $0.number?.isFinite == true }) else { return nil }
                orderAxis = Column(id: "C\(last + 1)", name: table.headers[last], kind: kind,
                                   values: values, dateDisplay: format)
                connectsOrder = marker == rankAxisMarker
                dataColumns = dataColumns.dropLast()
            }
        }
        let variables = dataColumns.map { j in
            Column(id: "C\(j + 1)", name: table.headers[j], kind: .numeric, values: table.rows.map { $0[j] })
        }
        guard let diagnostics = try? MovingAverage.diagnostics(residuals, plots: plots, variables: variables, cancellation: {}) else { return nil }
        return .init(diagnostics: diagnostics, fits: fits, residuals: residuals, fourPack: fourPack,
                     orderAxis: orderAxis, connectsOrder: connectsOrder)
    }
}
