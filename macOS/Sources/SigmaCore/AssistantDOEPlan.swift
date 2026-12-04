import Foundation

public enum AssistantDOEPlan {
    public static let title = "Планирование и создание плана"

    public enum Kind: String, CaseIterable, Identifiable {
        case screening = "XPBDES", modeling = "XFFDES"
        public var id: Self { self }
        public var title: String {
            switch self {
            case .screening: "Отсеивающий план"
            case .modeling: "План для построения модели"
            }
        }
        public var factors: ClosedRange<Int> { self == .screening ? 6...15 : 2...5 }
    }

    public enum Goal: Int, Codable, CaseIterable, Identifiable, Sendable {
        case none, minimize, target, maximize
        public var id: Self { self }
        public var title: String {
            switch self {
            case .none: "Без цели оптимизации"
            case .minimize: "Минимум"
            case .target: "Целевое значение"
            case .maximize: "Максимум"
            }
        }
    }

    public struct Objective: Codable, Equatable, Sendable {
        public let goal: Goal
        public let target: Double?
    }

    struct Options {
        var factors: [TwoLevelFactorial.Factor]
        var response: String
        var fold = false
        var replicates: Int?
        var goal = Goal.none
        var target: Double?
        var seed: UInt64?
        var randomize = true
    }

    public static func replicates(factors: Int, categorical: Int) -> [Int] {
        if factors == 2 { return [2, 4, 6] }
        return Array((factors == categorical ? 2 : 1)...5)
    }

    public static func size(kind: Kind, factors: Int, categorical: Int, replicates: Int,
                            folded: Bool) -> (base: Int, blocks: Int, centers: Int, total: Int) {
        if kind == .screening {
            let base = factors <= 9 ? 12 : 20
            return (base, 1, 0, base * (folded ? 2 : 1))
        }
        let base = 1 << min(4, factors)
        let blocks = factors == 2 ? replicates / 2 : replicates
        let perBlock = categorical == factors ? 0 : categorical == 0 ? 3 : 2 * (1 << categorical)
        let centers = perBlock * blocks
        return (base, blocks, centers, base * replicates + centers)
    }

    static func create(_ kind: Kind, options: Options, command: String, in workbook: inout Workbook,
                       sheetID: Int, cancellation: () throws -> Void) throws -> (Int, AnalysisRun) {
        let factors = options.factors, n = factors.count
        let categorical = factors.count(where: \.isText)
        let response = options.response.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = factors.map(\.name) + ["StdOrder", "RunOrder", "CenterPt", "Blocks", response]
        guard kind.factors.contains(n), !response.isEmpty,
              Set(names.map { $0.lowercased() }).count == names.count else {
            throw SigmaError.invalid("Укажите допустимое число факторов и уникальные названия факторов и отклика.")
        }
        guard (options.goal == .target) == (options.target != nil),
              options.target.map({ $0.isFinite && $0 != WorkbookReading.minitabMissingNumber }) != false,
              kind == .screening || !options.fold,
              !options.fold || n <= 9 else {
            throw SigmaError.invalid("Проверьте цель, целевое значение и параметры свёртки.")
        }
        let choices = replicates(factors: n, categorical: categorical)
        let reps = options.replicates ?? (kind == .screening ? 1 : choices[0])
        guard kind == .screening ? reps == 1 && options.goal == .none : choices.contains(reps) else {
            throw SigmaError.invalid("Выберите допустимое число повторов.")
        }
        let info = size(kind: kind, factors: n, categorical: categorical, replicates: reps, folded: options.fold)
        var settings = TwoLevelFactorial.Options(factors: factors, runs: info.base)
        settings.plackettBurman = kind == .screening
        settings.replicates = reps
        settings.blockCount = info.blocks
        settings.centerPoints = info.centers / info.blocks / (1 << categorical)
        settings.randomize = options.randomize && !options.fold
        settings.seed = options.seed
        let plan = try TwoLevelFactorial.make(settings, cancellation: cancellation)
        var layout = plan.layout
        layout.assistantObjective = .init(goal: options.goal, target: options.target)

        var staged = workbook
        let columns = plan.columns + [.init(id: "C\(plan.columns.count + 1)", name: response, kind: .numeric,
                                           values: Array(repeating: .missing, count: plan.rowCount))]
        let id = try staged.storeFactorialPlan(columns, layout: layout, title: kind.title, sourceID: sheetID,
                                               cancellation: cancellation)
        guard var sheet = staged.sheets.first(where: { $0.id == id }) else { throw Statistics.rangeError }
        if options.fold {
            var foldOptions = ModifyDesign.Options()
            foldOptions.fold = []
            sheet = try ModifyDesign.apply(foldOptions, to: sheet, cancellation: cancellation)
            if options.randomize {
                var random = ModifyDesign.Options()
                random.randomize = true
                random.seed = options.seed.flatMap(Int.init(exactly:))
                random.sort = layout.runOrder
                sheet = try ModifyDesign.apply(random, to: sheet, cancellation: cancellation)
            }
            try staged.replaceSheet(sheet, cancellation: cancellation)
        }
        guard sheet.rowCount == info.total else { throw Statistics.rangeError }
        let rows: [[Cell]] = [
            [.text("Отклик"), .text(response), .missing], [.text("Цель"), .text(options.goal.title), .missing],
            [.text("Блоки"), .missing, .number(Double(info.blocks))], [.text("Повторы"), .missing, .number(Double(reps))],
            [.text("Центральные точки"), .missing, .number(Double(info.centers))],
            [.text("Всего опытов"), .missing, .number(Double(info.total))]
        ] + (options.target.map { [[Cell.text("Целевое значение"), .missing, .number($0)]] } ?? [])
        var report = plan.report(in: sheet, stored: true, totalRuns: info.total)
        report.title = "Помощник · " + kind.title
        report.minitabSourceColumns = sheet.columns.map(\.id)
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        report.offersCollectionForm = true
        report.offersExperimentChecklist = true
        if kind == .screening { report.offersScreeningModel = true }
        let pairs = kind == .screening ? 0 : n * (n - 1) / 2
        let df = info.total - n - pairs - info.blocks - (info.centers > 0 ? 1 : 0)
        let informationRows = info.total - info.centers
        report.minitabTables = [
            .init(section: nil, title: "Параметры эксперимента", headers: ["Параметр", "Описание", "Число"], rows: rows),
            try detection(df: df, standardError: 2 / sqrt(Double(informationRows)), cancellation: cancellation)
        ]
        try cancellation()
        workbook = staged
        return (id, report)
    }

    private static func detection(df: Int, standardError: Double, cancellation: () throws -> Void) throws -> MinitabProjectTable {
        guard df > 0 else { throw Statistics.rangeError }
        let degrees = Double(df)
        let critical = try StudentT.inverseSurvival(0.05, df: degrees)
        let rows: [[Cell]] = try [0.6, 0.8].map { target in
            var low = 0.0
            var high = critical + 8
            for _ in 0..<36 {
                try cancellation()
                let delta = (low + high) / 2
                let power = try StudentT.noncentralTail(critical, df: degrees, delta: delta, upper: true)
                    + StudentT.noncentralTail(-critical, df: degrees, delta: delta, upper: false)
                if power < target { low = delta } else { high = delta }
            }
            return [.number(target * 100), .number((low + high) / 2 * standardError)]
        }
        return .init(section: nil, title: "Обнаруживаемый эффект",
                     headers: ["Мощность, %", "Эффект в единицах стандартного отклонения"], rows: rows)
    }
}
