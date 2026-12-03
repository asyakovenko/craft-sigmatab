import Foundation

public enum SplitPlotDesign {
    public static let title = "Двухуровневый план с трудноизменяемыми факторами"

    public struct Layout: Codable, Equatable, Sendable {
        public let wholePlots: String
        public let hardToChange: [String]
        public let baseWholePlots: Int?
        public let baseSubplots: Int?
        public let wholeReplicates: Int?
        public let subplotReplicates: Int?
        public let fraction: Int?

        func isValid(factors: [String], roles: [String], columns: Set<String>) -> Bool {
            let count = hardToChange.count
            return (2...7).contains(factors.count) && (1...min(3, factors.count - 1)).contains(count)
                && Set(hardToChange).count == count && Set(hardToChange).isSubset(of: Set(factors))
                && !roles.contains(wholePlots) && columns.contains(wholePlots)
                && [baseWholePlots, baseSubplots, wholeReplicates, subplotReplicates, fraction]
                    .compactMap { $0 }.allSatisfy { $0 > 0 }
        }
    }

    public struct Profile: Hashable, Sendable {
        public let wholePlots: Int
        public let subplots: Int
        let definingWords: [String]
        let plotWords: [String]

        public var fractions: Int { 1 << definingWords.count }
        public var label: String { "\(wholePlots) × \(subplots)" + (fractions > 1 ? " · 1/\(fractions)" : "") }
    }

    public struct Options: Sendable {
        public let factors: [TwoLevelFactorial.Factor]
        public let hardToChange: Int
        public var wholePlots: Int?
        public var subplots: Int?
        public var wholeReplicates = 1
        public var subplotReplicates = 1
        public var blockOnReplicates = false
        public var fraction: Int?
        public var aliasOrder = 2
        public var randomize = false
        public var seed: UInt64?

        public init(factors: [TwoLevelFactorial.Factor], hardToChange: Int) {
            self.factors = factors
            self.hardToChange = hardToChange
        }
    }

    public struct Plan: Sendable {
        public let columns: [Column]
        public let layout: FactorialAnalysis.Layout
        public let baseRuns: Int
        public let totalWholePlots: Int
        public let runsPerWholePlot: Int
        public let blockCount: Int
        public let resolution: Int?
        public let generators: [String]
        public let wholePlotGenerators: [String]
        public let wholePlotAliases: [String]
        public let definingRelation: [String]
        public let aliases: [String]

        public func store(in workbook: inout Workbook, worksheetID: Int, cancellation: () throws -> Void = {}) throws -> Int {
            try workbook.storeFactorialPlan(columns, layout: layout, title: SplitPlotDesign.title,
                                            sourceID: worksheetID, cancellation: cancellation)
        }

        public func report(in sheet: Worksheet, brief: Int = 2, stored: Bool = false) -> AnalysisRun {
            var details = FactorialDesignReport(generators: generators, blockGenerators: [],
                                                definingRelation: brief >= 4 ? definingRelation : [],
                                                aliases: brief >= 2 ? aliases : [], showMatrix: brief >= 3,
                                                matrix: brief >= 3 && !stored ? columns : nil)
            details.wholePlotGenerators = wholePlotGenerators
            if brief >= 2 { details.wholePlotAliases = wholePlotAliases }
            var metrics: [AnalysisMetric] = [
                .init("Факторы", Double(layout.factors.count)),
                .init("Трудноизменяемые факторы", Double(layout.splitPlot?.hardToChange.count ?? 0)),
                .init("Опыты базового плана", Double(baseRuns)),
                .init("Целые участки", Double(totalWholePlots)),
                .init("Опыты на целый участок", Double(runsPerWholePlot)),
                .init("Повторы целых участков", Double(layout.splitPlot?.wholeReplicates ?? 0)),
                .init("Повторы подучастков", Double(layout.splitPlot?.subplotReplicates ?? 0)),
                .init("Блоки", Double(blockCount)),
                .init("Всего опытов", Double(totalWholePlots * runsPerWholePlot))
            ]
            if let resolution { metrics.append(.init("Разрешение", Double(resolution))) }
            return AnalysisRun(title: SplitPlotDesign.title, worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: columns.dropFirst(5).map(\.name), metrics: metrics,
                               twoLevelFactorial: details)
        }
    }

    public static func profiles(factors: Int, hardToChange: Int) -> [Profile] {
        catalogue[factors]?[hardToChange] ?? []
    }

    private static let letters = Array("ABCDEFG")

    private static func mask(_ word: some StringProtocol) -> Int {
        word.reduce(0) { $0 | (1 << letters.firstIndex(of: $1)!) }
    }

    private static func word(_ mask: Int) -> String {
        mask == 0 ? "I" : String(letters.indices.filter { mask & (1 << $0) != 0 }.map { letters[$0] })
    }

    private static func high(_ setting: Int, term: Int) -> Bool {
        (term & ~setting).nonzeroBitCount.isMultiple(of: 2)
    }

    public static func make(_ options: Options, cancellation: () throws -> Void = {}) throws -> Plan {
        try cancellation()
        let factors = options.factors, count = factors.count
        let hard = options.hardToChange
        let available = profiles(factors: count, hardToChange: hard)
        let profile = available.first { candidate in
            candidate.wholePlots == (options.wholePlots ?? 1 << hard)
                && candidate.subplots == (options.subplots ?? 1 << (count - hard))
        }
        let invalid = SigmaError.invalid("Выберите сочетание целых участков и подучастков из каталога split-plot.")
        guard let profile, (1...50).contains(options.wholeReplicates), (1...50).contains(options.subplotReplicates),
              (1...count).contains(options.aliasOrder) || options.aliasOrder == 2 else { throw invalid }
        let names = factors.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard !names.contains("wholeplots"), !names.contains("whole plots"), !names.contains("pttype") else {
            throw SigmaError.invalid("Укажите имена факторов, отличные от служебных столбцов.")
        }
        try TwoLevelFactorial.validate(factors)
        let maxFraction = profile.fractions, fraction = options.fraction ?? maxFraction
        guard (1...maxFraction).contains(fraction), options.fraction == nil || maxFraction > 1 else { throw invalid }

        let terms = profile.definingWords.map(mask)
        let plots = profile.plotWords.map(mask)
        let orthogonal = 1 << count
        let signs = terms.indices.map { (fraction - 1) & (1 << $0) != 0 }
        var design = Array(repeating: [Int](), count: profile.wholePlots)
        for setting in 0..<orthogonal where zip(terms, signs).allSatisfy({ high(setting, term: $0) == $1 }) {
            let plot = plots.enumerated().reduce(0) { $0 | (high(setting, term: $1.element) ? 1 << $1.offset : 0) }
            design[plot].append(setting)
        }
        guard design.allSatisfy({ $0.count == profile.subplots }) else { throw invalid }
        let perPlot = profile.subplots * options.subplotReplicates
        let totalPlots = profile.wholePlots * options.wholeReplicates
        let rows = totalPlots * perPlot
        guard rows <= 100_000, rows <= WorkbookReading.maxCells / (count + 5) else { throw Statistics.rangeError }

        let blocks = options.blockOnReplicates ? options.wholeReplicates : 1
        let plotsPerBlock = totalPlots / blocks
        var order = Array(0..<totalPlots)
        var subplotOrder = Array(repeating: Array(0..<perPlot), count: totalPlots)
        if options.randomize {
            var random = GageWorksheet.RandomKeys(base: Double(options.seed ?? UInt64.random(in: 1...1_000_000_000)))
            subplotOrder = try order.map { _ in try random.permutation(perPlot, cancellation: cancellation) }
            let wholeOrder = try (0..<blocks).map { block in
                try random.permutation(plotsPerBlock, cancellation: cancellation).map { $0 + block * plotsPerBlock }
            }
            order = try random.permutation(blocks, cancellation: cancellation).flatMap { wholeOrder[$0] }
        }

        var data = Array(repeating: [Cell](), count: count + 5)
        for plot in order {
            try cancellation()
            let settings = design[plot % profile.wholePlots]
            for index in subplotOrder[plot] {
                let setting = settings[index % profile.subplots]
                data[0].append(.number(Double(plot * perPlot + index + 1)))
                data[1].append(.number(Double(data[1].count + 1)))
                data[2].append(.number(1))
                data[3].append(.number(Double(plot / plotsPerBlock + 1)))
                data[4].append(.number(Double(plot + 1)))
                for (factor, levels) in factors.enumerated() {
                    data[factor + 5].append(setting & (1 << factor) == 0 ? levels.low : levels.high)
                }
            }
        }
        let namesByColumn = ["StdOrder", "RunOrder", "CenterPt", "Blocks", "WholePlots"] + factors.map(\.name)
        let columns = data.enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: namesByColumn[index], kind: values[0].number == nil ? .text : .numeric, values: values)
        }
        let factorIDs = columns.dropFirst(5).map(\.id)
        let levels = Dictionary(uniqueKeysWithValues: zip(factorIDs, factors).map { ($0, [$1.low, $1.high]) })
        let layout = FactorialAnalysis.Layout(factors: factorIDs, block: "C4", center: "C3", runOrder: "C2", coded: false,
                                              levels: levels, standardOrder: "C1",
                                              splitPlot: Layout(wholePlots: "C5", hardToChange: Array(factorIDs.prefix(hard)),
                                                                baseWholePlots: profile.wholePlots, baseSubplots: profile.subplots,
                                                                wholeReplicates: options.wholeReplicates, subplotReplicates: options.subplotReplicates,
                                                                fraction: options.fraction))
        let relation = terms.enumerated().reduce([(term: 0, positive: true)]) { accumulated, item in
            accumulated + accumulated.map { ($0.term ^ item.element, $0.positive == signs[item.offset]) }
        }
        let unsigned = Set(relation.map(\.term))
        let defining = relation.dropFirst().sorted { termPrecedes($0.term, $1.term) }
        let generators = terms.enumerated().map { index, term in
            let output = 1 << (Int.bitWidth - term.leadingZeroBitCount - 1)
            return word(output) + " = " + (signs[index] ? "" : "−") + word(term ^ output)
        }
        var seen = Set<Int>()
        var aliases: [String] = []
        for representative in (0..<orthogonal).sorted(by: termPrecedes)
            where representative.nonzeroBitCount <= options.aliasOrder && !seen.contains(representative) {
            let equivalent = relation.map { (representative ^ $0.term, $0.positive) }.sorted { termPrecedes($0.0, $1.0) }
            seen.formUnion(equivalent.map(\.0))
            if equivalent.count > 1 {
                aliases.append(word(representative) + equivalent.dropFirst().map { ($0.1 ? " + " : " − ") + word($0.0) }.joined())
            }
        }
        let hardMembers = Set((0..<(1 << hard)).flatMap { factor in unsigned.map { $0 ^ factor } })
        let wholeMembers = plots.reduce([0]) { partial, term in partial + partial.map { $0 ^ term } }
        let aliasedToPlots = Set(wholeMembers.flatMap { member in unsigned.map { member ^ $0 } }).subtracting(hardMembers)
        return Plan(columns: columns, layout: layout, baseRuns: profile.wholePlots * profile.subplots,
                    totalWholePlots: totalPlots, runsPerWholePlot: perPlot, blockCount: blocks,
                    resolution: defining.first?.term.nonzeroBitCount, generators: generators,
                    wholePlotGenerators: profile.plotWords, wholePlotAliases: aliasedToPlots.sorted(by: termPrecedes).map(word),
                    definingRelation: terms.isEmpty ? [] : ["I"] + defining.map { ($0.positive ? "+ " : "− ") + word($0.term) },
                    aliases: aliases)
    }

    private static func termPrecedes(_ first: Int, _ second: Int) -> Bool {
        if first.nonzeroBitCount != second.nonzeroBitCount { return first.nonzeroBitCount < second.nonzeroBitCount }
        return word(first) < word(second)
    }

    // MtbCore.dll 22.6, CmCmndDOESPDesign::mFillSPDesignCatalog.
    private static let catalogue: [Int: [Int: [Profile]]] = {
        func entry(_ whole: Int, _ sub: Int, _ design: String, _ structure: String) -> Profile {
            Profile(wholePlots: whole, subplots: sub, definingWords: design.split(separator: " ").map(String.init),
                    plotWords: structure.split(separator: " ").map(String.init))
        }
        return [
            2: [
                1: [
                    entry(2, 2, "", "A"),
                ],
            ],
            3: [
                1: [
                    entry(2, 4, "", "A"),
                ],
                2: [
                    entry(4, 2, "", "A B"),
                ],
            ],
            4: [
                1: [
                    entry(2, 8, "", "A"),
                    entry(2, 4, "ABCD", "A"),
                    entry(4, 4, "", "A BCD"),
                ],
                2: [
                    entry(4, 4, "", "A B"),
                ],
                3: [
                    entry(8, 2, "", "A B C"),
                ],
            ],
            5: [
                1: [
                    entry(2, 16, "", "A"),
                    entry(2, 8, "ABCDE", "A"),
                    entry(4, 8, "", "A BCDE"),
                    entry(2, 4, "ABCD ABE", "A"),
                    entry(4, 4, "ABCE", "A DE"),
                    entry(8, 4, "", "A BCD DE"),
                ],
                2: [
                    entry(4, 8, "", "A B"),
                    entry(4, 4, "ABCDE", "A B"),
                    entry(8, 4, "", "A B CDE"),
                ],
                3: [
                    entry(8, 4, "", "A B C"),
                ],
            ],
            6: [
                1: [
                    entry(2, 32, "", "A"),
                    entry(2, 16, "ABCDEF", "A"),
                    entry(4, 16, "", "A BCDEF"),
                    entry(2, 8, "ABCE ABDF", "A"),
                    entry(4, 8, "ACDEF", "A BCE"),
                    entry(8, 8, "", "A BCE CDEF"),
                ],
                2: [
                    entry(4, 16, "", "A B"),
                    entry(4, 8, "ABCDEF", "A B"),
                    entry(8, 8, "", "A B CDEF"),
                    entry(4, 4, "ABCE ACDF", "A B"),
                    entry(8, 4, "ACDF", "A B CE"),
                    entry(16, 4, "", "A B CE CDF"),
                ],
                3: [
                    entry(8, 8, "", "A B C"),
                    entry(8, 4, "ABCDEF", "A B C"),
                    entry(16, 4, "", "A B C DEF"),
                ],
            ],
            7: [
                1: [
                    entry(2, 64, "", "A"),
                    entry(2, 32, "ABCDEFG", "A"),
                    entry(4, 32, "", "A BCDEFG"),
                    entry(2, 16, "ABDF ABCEG", "A"),
                    entry(4, 16, "ACDEFG", "A BDF"),
                    entry(8, 16, "", "A BDF CDEFG"),
                    entry(4, 8, "BCF ABCEG", "A BDE"),
                    entry(8, 8, "ABCFG", "A BCE BDF"),
                    entry(16, 8, "", "A BCE BDF CFG"),
                ],
                2: [
                    entry(4, 32, "", "A B"),
                    entry(4, 16, "ABCDEFG", "A B"),
                    entry(8, 16, "", "A B CDEFG"),
                    entry(4, 8, "ACDF ABCEG", "A B"),
                    entry(8, 8, "ABCEG", "A B CDF"),
                    entry(16, 8, "", "A B CDF CEG"),
                ],
                3: [
                    entry(8, 16, "", "A B C"),
                    entry(8, 8, "ABCDEFG", "A B C"),
                    entry(16, 8, "", "A B C DEFG"),
                ],
            ],
        ]
    }()
}
