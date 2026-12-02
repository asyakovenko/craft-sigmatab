import Foundation

extension ExpandedGage {
    public static func worksheetModel(_ formula: String, in sheet: Worksheet, fixed: Set<String> = [],
                                      partVariation: String = "") throws -> (factors: [Column], model: Model) {
        let terms = try SessionSyntax.read("MGAGE \(formula)"[...], number: 1).tokens.dropFirst()
        let partTerms = try SessionSyntax.read("VARPART \(partVariation)"[...], number: 1).tokens.dropFirst()
        return try worksheetModel(Array(terms), in: sheet, fixed: fixed, partVariation: Array(partTerms))
    }

    static func worksheetModel(_ tokens: [SessionSyntax.Token], in sheet: Worksheet, fixed: Set<String>,
                               partVariation: [SessionSyntax.Token], factorLimit: Int = 10) throws -> (factors: [Column], model: Model) {
        var parser = ExpandedGageFormula(tokens: tokens, sheet: sheet)
        let terms = try parser.read()
        let declarations = terms.filter { $0.factors.count == 1 }
        let nesting = declarations.compactMap { term -> RegressionNesting? in
            guard let factor = term.factors.first, !term.parents.isEmpty else { return nil }
            return RegressionNesting(factor, within: term.parents.sorted())
        }
        let parents = Dictionary(uniqueKeysWithValues: nesting.map { ($0.predictorID, $0.parentIDs) })
        func validParents(_ term: ExpandedGageFormula.Term) -> Bool {
            term.parents == Set(term.factors.flatMap { parents[$0] ?? [] })
                && term.parents.isDisjoint(with: term.factors)
        }
        guard !terms.isEmpty, terms.allSatisfy(validParents), declarations.count <= factorLimit else { throw parser.error }
        let factors = try declarations.compactMap(\.factors.first).map {
            try SessionCommands.column(.init(value: $0), in: sheet)
        }
        var partParser = ExpandedGageFormula(tokens: partVariation, sheet: sheet)
        let part = try partParser.read()
        guard part.allSatisfy(validParents) else { throw parser.error }
        return (factors, Model(terms: terms.map { RegressionTerm($0.factors) }, nesting: nesting,
                               fixed: fixed, partVariation: Set(part.map { RegressionTerm($0.factors) })))
    }
}

struct ExpandedGageFormula {
    struct Term {
        let factors: [String]
        let parents: Set<String>
        var key: Set<String> { Set(factors) }
    }

    let tokens: [SessionSyntax.Token]
    let sheet: Worksheet
    var next = 0
    let error = SigmaError.invalid("Проверьте формулу модели. Задайте факторы, взаимодействия через * и вложение в скобках.")

    mutating func read() throws -> [Term] {
        var terms: [Term] = []
        var keys = Set<Set<String>>()
        var subtract = false
        while next < tokens.count {
            if take("-") { subtract = true }
            let first = try readTerm()
            var block = [first]
            while take("|") || take("!") {
                block.append(try readTerm())
                guard block.count <= 10 else { throw error }
            }
            let items = block.count == 1 ? block : crossed(block)
            for item in items {
                if subtract {
                    guard keys.remove(item.key) != nil else { throw error }
                    terms.removeAll { $0.key == item.key }
                } else {
                    guard keys.insert(item.key).inserted else { throw error }
                    terms.append(item)
                }
            }
        }
        return terms
    }

    private func crossed(_ terms: [Term]) -> [Term] {
        var combinations: [[Term]] = [[]]
        for term in terms { combinations += combinations.map { $0 + [term] } }
        return combinations.dropFirst().compactMap { members -> Term? in
            let factors = members.flatMap(\.factors)
            let parents = Set(members.flatMap(\.parents))
            guard Set(factors).count == factors.count, parents.isDisjoint(with: factors) else { return nil }
            return Term(factors: factors, parents: parents)
        }.enumerated().sorted {
            if $0.element.factors.count != $1.element.factors.count { return $0.element.factors.count < $1.element.factors.count }
            return $0.offset < $1.offset
        }.map(\.element)
    }

    private mutating func readTerm() throws -> Term {
        var factors = [try identifier()]
        while take("*") { factors.append(try identifier()) }
        var parents = Set<String>()
        if take("(") {
            repeat {
                guard parents.insert(try identifier()).inserted else { throw error }
            } while !take(")")
        }
        guard Set(factors).count == factors.count, parents.isDisjoint(with: factors) else { throw error }
        return Term(factors: factors, parents: parents)
    }

    private mutating func identifier() throws -> String {
        guard tokens.indices.contains(next) else { throw error }
        let token = tokens[next]
        guard token.quoted || (!token.value.isEmpty && token.value.first?.isLetter == true &&
                               token.value.allSatisfy { $0.isLetter || $0.isNumber }) else { throw error }
        next += 1
        return try SessionCommands.column(token, in: sheet).id
    }

    private mutating func take(_ symbol: String) -> Bool {
        guard tokens.indices.contains(next), !tokens[next].quoted, tokens[next].value == symbol else { return false }
        next += 1
        return true
    }
}
