import Foundation

public struct WorksheetConditionalFormat: Equatable, Sendable {
    public enum Criterion: String, CaseIterable, Codable, Sendable {
        case missing = "MISSING", greater = "GT", less = "LT", between = "BETWEEN", outside = "NOTBETWEEN"
        case equal = "EQUALS", matches = "VALUES", doesNotMatch = "NOVALUES", contains = "TEXT"
        case yesterday = "YESTERDAY", today = "TODAY", lastDays = "LAST", lastWeek = "LWEEK", thisWeek = "TWEEK"
        case lastMonth = "LMONTH", thisMonth = "TMONTH"
        case highest = "HVALUE", highestPercent = "HPERCENT", lowest = "LVALUE", lowestPercent = "LPERCENT"
        case mostFrequent = "MFREQUENT", mostFrequentPercent = "MPERCENT"
        case leastFrequent = "BFREQUENT", leastFrequentPercent = "BPERCENT"
        case outlier = "OUTLIER", specification = "SPECIFICATION", control = "CONTROL"
        case largeResidual = "RESIDUAL", unusualPredictors = "UNUSUAL"

        public var title: String {
            switch self {
            case .missing: "Пропущенные значения"
            case .greater: "Больше"
            case .less: "Меньше"
            case .between: "Между"
            case .outside: "Вне диапазона"
            case .equal: "Равно"
            case .matches: "Совпадает со списком"
            case .doesNotMatch: "Вне списка"
            case .contains: "Текст содержит"
            case .yesterday: "Вчера"
            case .today: "Сегодня"
            case .lastDays: "За последние дни"
            case .lastWeek: "Прошлая неделя"
            case .thisWeek: "Эта неделя"
            case .lastMonth: "Прошлый месяц"
            case .thisMonth: "Этот месяц"
            case .highest: "Наибольшие значения"
            case .highestPercent: "Процент наибольших"
            case .lowest: "Наименьшие значения"
            case .lowestPercent: "Процент наименьших"
            case .mostFrequent: "Наиболее частые значения"
            case .mostFrequentPercent: "Процент наиболее частых"
            case .leastFrequent: "Наименее частые значения"
            case .leastFrequentPercent: "Процент наименее частых"
            case .outlier: "Выбросы"
            case .specification: "За пределами допуска"
            case .control: "Выход за контрольные границы"
            case .largeResidual: "Большие остатки"
            case .unusualPredictors: "Необычные значения предикторов"
            }
        }

        public static var dateCriteria: [Self] {
            [.yesterday, .today, .lastDays, .lastWeek, .thisWeek, .lastMonth, .thisMonth]
        }

        public var usesModel: Bool { self == .largeResidual || self == .unusualPredictors }

        var isRanked: Bool { [.highest, .highestPercent, .lowest, .lowestPercent].contains(self) }

        var isFrequency: Bool { [.mostFrequent, .mostFrequentPercent, .leastFrequent, .leastFrequentPercent].contains(self) }

        var isPercentage: Bool { [.highestPercent, .lowestPercent, .mostFrequentPercent, .leastFrequentPercent].contains(self) }

        var isUpperRank: Bool { [.highest, .highestPercent, .mostFrequent, .mostFrequentPercent].contains(self) }
    }

    public struct Style: Equatable, Sendable {
        public var fill: Int?
        public var text: Int?
        public var bold: Bool?
        public var italic: Bool?
        public var underline: Bool?

        public init(fill: Int? = nil, text: Int? = nil, bold: Bool? = nil, italic: Bool? = nil, underline: Bool? = nil) {
            self.fill = fill
            self.text = text
            self.bold = bold
            self.italic = italic
            self.underline = underline
        }

        public static let green = Style(fill: 64, text: 69, bold: false, italic: false, underline: false)

        init(_ value: [String: Any]) {
            func flag(_ key: String) -> Bool? {
                value[key + "Set"] as? Int == 1 ? (value[key] as? Int ?? 0) != 0 : nil
            }
            fill = value["FillColorSet"] as? Int == 1 ? value["FillColor"] as? Int : nil
            text = value["TextColorSet"] as? Int == 1 ? value["TextColor"] as? Int : nil
            bold = flag("Bold")
            italic = flag("Italic")
            underline = flag("Underline")
        }

        func write(into raw: inout [String: Any]) {
            for (key, value) in [("FillColor", fill), ("TextColor", text),
                                 ("Bold", bold.map { $0 ? 1 : 0 }),
                                 ("Italic", italic.map { $0 ? 1 : 0 }),
                                 ("Underline", underline.map { $0 ? 1 : 0 })] {
                raw[key + "Set"] = value == nil ? 0 : 1
                raw[key] = value ?? 0
            }
        }
    }

    public struct ManagedRule: Equatable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        public var style: Style?
    }

    public let criterion: Criterion
    public let values: [Cell]
    public var style: Style
    private var outlierIQRType = 0
    private var controlBiased = false
    private var controlIndividualMethod = 0
    private var controlSubgroupMethod = 0
    private var controlMovingSpan = 2
    private var unusualPredictorsNativeLimit: Double = 2

    public init(_ criterion: Criterion, values: [Cell] = [], style: Style = .green) {
        self.criterion = criterion
        self.values = values
        self.style = style
    }

    private var controlParameters: (attribute: Bool, size: Int)? {
        guard criterion == .control, values.count == 2, let type = values[0].number, type == 1 || type == 2,
              let size = values[1].number.flatMap(Int.init(exactly:)), (1...Int(Int32.max)).contains(size) else { return nil }
        return (type == 2, size)
    }

    func native(for kind: Column.Kind) throws -> [String: Any] {
        func encoded(_ cell: Cell) -> Any? {
            switch cell {
            case .number(let value): return kind != .text && value.isFinite ? value : nil
            case .text(let value): return kind == .text ? value : nil
            case .missing: return nil
            }
        }
        let error = SigmaError.invalid("Параметры правила «\(criterion.title)» не соответствуют типу столбца.")
        let encodedValues = values.compactMap(encoded)
        var value: [String: Any] = ["ClassId": 0, "Class_Version": [1, 1, 1]]
        let key: Int
        switch criterion {
        case .missing:
            guard values.isEmpty else { throw error }
            key = 0
        case .greater, .less, .equal:
            guard values.count == 1, let first = encodedValues.first else { throw error }
            key = kind == .text ? 2 : 1
            value["Value"] = first
            value["Operator"] = criterion == .greater ? 1 : criterion == .less ? 2 : 0
        case .between, .outside:
            guard values.count == 2, encodedValues.count == 2, !Cell.levelPrecedes(values[1], values[0]) else { throw error }
            key = (criterion == .between ? 5 : 16) + (kind == .text ? 1 : 0)
            value["Lo"] = encodedValues[0]
            value["Up"] = encodedValues[1]
        case .contains:
            guard kind == .text, values.count == 1, let first = encodedValues.first as? String, !first.isEmpty else { throw error }
            key = 7
            value["Value"] = first
        case .matches, .doesNotMatch:
            guard !values.isEmpty, encodedValues.count == values.count else { throw error }
            key = kind == .text ? 10 : 9
            value["Values"] = encodedValues
            value["Equals"] = criterion == .matches ? 1 : 0
            if kind != .text { value["DateTime"] = kind == .dateSerial ? 1 : 0 }
        case .yesterday, .today, .lastDays, .lastWeek, .thisWeek, .lastMonth, .thisMonth:
            guard kind == .dateSerial, values.count == (criterion == .lastDays ? 1 : 0),
                  let range = Criterion.dateCriteria.firstIndex(of: criterion) else { throw error }
            let count = values.first?.number.flatMap(Int.init(exactly:)) ?? 0
            guard criterion != .lastDays || (1...1_000_000).contains(count) else { throw error }
            key = 8
            value["DateRange"] = range
            value["X"] = count
        case .highest, .highestPercent, .lowest, .lowestPercent:
            guard kind != .text, values.count == 1, let count = values.first?.number.flatMap(Int.init(exactly:)),
                  (1...(criterion.isPercentage ? 100 : WorkbookReading.maxCells)).contains(count) else { throw error }
            key = 11
            value["Value"] = count
            value["Operator"] = criterion.isUpperRank ? 1 : 2
            value["Percent"] = criterion.isPercentage ? 1 : 0
        case .mostFrequent, .mostFrequentPercent, .leastFrequent, .leastFrequentPercent:
            guard values.count == 1, let count = values.first?.number.flatMap(Int.init(exactly:)),
                  (1...(criterion.isPercentage ? 100 : WorkbookReading.maxCells)).contains(count) else { throw error }
            key = 12
            value["Value"] = count
            value["Percent"] = criterion.isPercentage ? 1 : 0
            value["Top"] = criterion.isUpperRank ? 1 : 0
        case .outlier:
            let deviation = values.first?.number
            guard kind != .text, values.isEmpty || (values.count == 1 && deviation.map { $0.isFinite && $0 >= 0 } == true) else {
                throw error
            }
            key = 14
            value["StdDev"] = deviation == nil ? 0 : 1
            value["K"] = deviation ?? 3
            value["IQRType"] = outlierIQRType
        case .specification:
            guard kind != .text, values.count == 2, !encodedValues.isEmpty,
                  values.allSatisfy({ $0 == .missing || $0.number.map { $0.isFinite && $0 != WorkbookReading.minitabMissingNumber } == true }),
                  values[0] == .missing || values[1] == .missing || Cell.levelPrecedes(values[0], values[1]) else {
                throw error
            }
            key = 13
            value["LSL"] = values[0].number ?? WorkbookReading.minitabMissingNumber
            value["USL"] = values[1].number ?? WorkbookReading.minitabMissingNumber
        case .largeResidual, .unusualPredictors:
            guard kind != .text else { throw error }
            let limit: Double
            if criterion == .largeResidual {
                guard values.count <= 1, values.isEmpty || values.first?.number.map({ $0.isFinite && $0 >= 0 }) == true
                else { throw error }
                limit = values.first?.number ?? 2
            } else {
                guard values.isEmpty else { throw error }
                limit = unusualPredictorsNativeLimit
            }
            key = 15
            value["Residual"] = criterion == .largeResidual ? 1 : 0
            value["Limit"] = limit
        case .control:
            guard kind != .text, let parameters = controlParameters else { throw error }
            key = parameters.attribute ? 4 : 3
            value["Class_Version"] = [1, 1, 1, 1]
            value["SubgroupSize"] = parameters.size
            if !parameters.attribute {
                value["Biased"] = controlBiased ? 1 : 0
                value["IndividualSigmaType"] = controlIndividualMethod
                value["RSpan"] = controlMovingSpan
                value["SubgroupSigmaType"] = controlSubgroupMethod
            }
        }
        style.write(into: &value)
        return ["Key": key, "Valid_DEP": 1, "Value": value]
    }

    init?(native rule: [String: Any]) {
        guard let key = rule["Key"] as? Int, let raw = rule["Value"] as? [String: Any] else { return nil }
        func cell(_ item: Any?) -> Cell? {
            if let text = item as? String { return .text(text) }
            if let number = item as? Double, number.isFinite { return .number(number) }
            return nil
        }
        let criterion: Criterion
        let values: [Cell]
        switch key {
        case 0: (criterion, values) = (.missing, [])
        case 1, 2:
            guard let value = cell(raw["Value"]), let operation = raw["Operator"] as? Int, (0...2).contains(operation) else { return nil }
            criterion = [.equal, .greater, .less][operation]
            values = [value]
        case 3, 4:
            guard let subgroup = cell(raw["SubgroupSize"])?.number,
                  let size = Int(exactly: subgroup), (1...Int(Int32.max)).contains(size) else { return nil }
            criterion = .control
            values = [.number(key == 3 ? 1 : 2), .number(subgroup)]
        case 5, 6, 16, 17:
            guard let low = cell(raw["Lo"]), let high = cell(raw["Up"]) else { return nil }
            (criterion, values) = (key < 16 ? .between : .outside, [low, high])
        case 7:
            guard let value = cell(raw["Value"]) else { return nil }
            (criterion, values) = (.contains, [value])
        case 8:
            guard let range = raw["DateRange"] as? Int, Criterion.dateCriteria.indices.contains(range) else { return nil }
            criterion = Criterion.dateCriteria[range]
            values = criterion == .lastDays ? [cell(raw["X"])].compactMap { $0 } : []
        case 9, 10:
            guard let list = raw["Values"] as? [Any], !list.isEmpty, let equals = raw["Equals"] as? Int else { return nil }
            (criterion, values) = (equals == 0 ? .doesNotMatch : .matches, list.compactMap(cell))
        case 11:
            guard let value = cell(raw["Value"]), let operation = raw["Operator"] as? Int,
                  (1...2).contains(operation), let percent = raw["Percent"] as? Int else { return nil }
            criterion = operation == 1 ? (percent == 0 ? .highest : .highestPercent) : (percent == 0 ? .lowest : .lowestPercent)
            values = [value]
        case 12:
            guard let value = cell(raw["Value"]), let percent = raw["Percent"] as? Int,
                  let top = raw["Top"] as? Int else { return nil }
            criterion = top == 0 ? (percent == 0 ? .leastFrequent : .leastFrequentPercent)
                                 : (percent == 0 ? .mostFrequent : .mostFrequentPercent)
            values = [value]
        case 13:
            guard let low = cell(raw["LSL"])?.number, let high = cell(raw["USL"])?.number else { return nil }
            criterion = .specification
            values = [low, high].map { $0 == WorkbookReading.minitabMissingNumber ? .missing : .number($0) }
        case 14:
            guard let deviation = raw["StdDev"] as? Int else { return nil }
            criterion = .outlier
            if deviation != 0 {
                guard let k = cell(raw["K"])?.number, k >= 0 else { return nil }
                values = [.number(k)]
            } else {
                values = []
            }
        case 15:
            guard let residual = raw["Residual"] as? Int, (0...1).contains(residual),
                  let limit = cell(raw["Limit"])?.number, residual == 0 || limit >= 0 else { return nil }
            criterion = residual == 1 ? .largeResidual : .unusualPredictors
            values = residual == 1 ? [.number(limit)] : []
        default: return nil
        }
        self.init(criterion, values: values, style: Style(raw))
        if criterion == .outlier { outlierIQRType = raw["IQRType"] as? Int ?? 0 }
        if criterion == .unusualPredictors { unusualPredictorsNativeLimit = raw["Limit"] as? Double ?? 2 }
        if criterion == .control {
            controlBiased = (raw["Biased"] as? Int ?? 0) != 0
            controlIndividualMethod = raw["IndividualSigmaType"] as? Int ?? 0
            controlSubgroupMethod = raw["SubgroupSigmaType"] as? Int ?? 0
            controlMovingSpan = raw["RSpan"] as? Int ?? 2
        }
    }

    func matches(in column: Column, at row: Int, allowed: Set<Cell>, limits: ClosedRange<Double>?,
                 threshold: Double?, outlierOrigin: Double) -> Bool {
        let cell = column.values[row]
        if criterion == .missing { return cell == .missing }
        guard cell != .missing else { return false }
        if criterion.isRanked {
            guard let value = cell.number, let threshold else { return false }
            return criterion.isUpperRank ? value >= threshold : value <= threshold
        }
        if Criterion.dateCriteria.contains(criterion) {
            guard column.kind == .dateSerial, let value = cell.number, let limits else { return false }
            return limits.contains(floor(value))
        }
        if criterion == .outlier {
            guard let value = cell.number, let limits else { return false }
            return !limits.contains(value - outlierOrigin)
        }
        if criterion == .specification {
            guard let value = cell.number, values.count == 2 else { return false }
            return values[0].number.map { value < $0 } == true || values[1].number.map { value > $0 } == true
        }
        guard let first = values.first else { return false }
        switch criterion {
        case .greater: return Cell.levelPrecedes(first, cell)
        case .less: return Cell.levelPrecedes(cell, first)
        case .equal:
            if let left = cell.number, let right = first.number {
                return abs(left - right) <= max(abs(left), abs(right)) * 1e-12
            }
            return cell == first
        case .between, .outside:
            guard values.count == 2 else { return false }
            let inside = !Cell.levelPrecedes(cell, first) && !Cell.levelPrecedes(values[1], cell)
            return criterion == .between ? inside : !inside
        case .matches: return allowed.contains(cell)
        case .doesNotMatch: return !allowed.contains(cell)
        case .contains:
            guard case .text(let text) = cell, case .text(let part) = first else { return false }
            return text.range(of: part, options: .literal) != nil
        default: return false
        }
    }

    func dateLimits(now: Date, calendar: Calendar) -> ClosedRange<Double>? {
        let today = calendar.startOfDay(for: now)
        func days(_ amount: Int, from date: Date = today) -> Date? { calendar.date(byAdding: .day, value: amount, to: date) }
        let start: Date?
        let end: Date?
        switch criterion {
        case .yesterday: start = days(-1); end = start
        case .today: start = today; end = today
        case .lastDays:
            guard let count = values.first?.number.flatMap(Int.init(exactly:)), (1...1_000_000).contains(count) else { return nil }
            start = days(1 - count); end = today
        case .lastWeek, .thisWeek:
            let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start
            start = criterion == .thisWeek ? thisWeek : thisWeek.flatMap { days(-7, from: $0) }
            end = start.flatMap { days(6, from: $0) }
        case .lastMonth, .thisMonth:
            let thisMonth = calendar.dateInterval(of: .month, for: today)?.start
            start = criterion == .thisMonth ? thisMonth : thisMonth.flatMap { calendar.date(byAdding: .month, value: -1, to: $0) }
            end = start.flatMap { calendar.dateInterval(of: .month, for: $0)?.end }.flatMap { days(-1, from: $0) }
        default: return nil
        }
        guard let start, let end else { return nil }
        return floor(WorksheetDates.serial(local: start))...floor(WorksheetDates.serial(local: end))
    }

    func outlierLimits(_ observations: [Double]) -> ClosedRange<Double>? {
        guard criterion == .outlier else { return nil }
        let low: Double
        let high: Double
        if let cutoff = values.first?.number {
            guard let sample = try? Statistics.meanAndDeviation(observations), let sd = sample.deviation else { return nil }
            let distance = cutoff * sd
            (low, high) = (sample.mean - distance, sample.mean + distance)
        } else {
            guard observations.count >= 3 else { return nil }
            if outlierIQRType == 1 {
                let sorted = observations.sorted()
                // Include the centre observation in both halves for Tukey's hinges.
                let size = (sorted.count + 1) / 2
                let lower = RankTests.median(Array(sorted.prefix(size)))
                let upper = RankTests.median(Array(sorted.suffix(size)))
                let distance = 1.5 * (upper - lower)
                (low, high) = (lower - distance, upper + distance)
            } else {
                guard let box = BoxPlotSummary.fit(observations, whiskersAtObservations: true) else { return nil }
                (low, high) = (box.low, box.high)
            }
        }
        guard low.isFinite, high.isFinite, low <= high else { return nil }
        return low...high
    }

    fileprivate func validateControlData(_ column: Column) throws {
        guard let parameters = controlParameters, parameters.attribute else { return }
        for (index, value) in column.values.prefix(column.dataRowCount).enumerated() {
            guard let count = value.number else { continue }
            if count < 0 || count > min(Double(parameters.size), 2_147_000_000) || count != count.rounded(.towardZero) {
                throw SigmaError.invalid("Строка \(index + 1): число дефектных изделий должно быть целым числом от 0 до размера выборки.")
            }
        }
    }

    fileprivate func controlRows(in column: Column) throws -> IndexSet {
        guard column.kind != .text, let parameters = controlParameters else { return [] }
        let data = column.sampleNumbers
        guard !data.isEmpty else { return [] }
        if parameters.attribute {
            try validateControlData(column)
            let sizes = Array<Double?>(repeating: Double(parameters.size), count: data.count)
            let chart = try ControlCharts.attributes(.p, counts: data, sizes: sizes)
            return IndexSet(chart.series.signals.map { $0.index - 1 })
        }
        let (origin, center, residual) = try ControlCharts.location(Statistics.observations(data), baseline: nil, historicalMean: nil)
        if parameters.size == 1 {
            let methods: [NormalCapability.Estimator] = [.averageMovingRange, .medianMovingRange, .successive]
            guard methods.indices.contains(controlIndividualMethod) else { return [] }
            let sigma = try NormalCapabilityDispersion.movingEstimate(
                data, method: methods[controlIndividualMethod], span: controlMovingSpan, correction: !controlBiased, cancellation: {}).sigma
            guard sigma > 0 else { return [] }
            let limits = try ControlCharts.limits(center, sigma, 3, origin: origin)
            return IndexSet(data.indices.filter { row in
                data[row].map { ControlCharts.outside($0 - origin, limits, sd: sigma, width: 3, centerResidual: residual) } ?? false
            })
        }
        guard data.count >= 2 else { return [] }
        let methods: [NormalCapability.Estimator] = [.ranges, .deviations, .pooled]
        guard methods.indices.contains(controlSubgroupMethod) else { return [] }
        let groups = try ControlCharts.groups(data, by: .size(min(parameters.size, data.count)))
        let layout = NormalCapabilityDispersion.Layout(data: data, groups: groups.map(\.values), individuals: false, labels: [])
        var settings = NormalCapability.Options()
        settings.withinCorrection = !controlBiased
        let sigma = try NormalCapabilityDispersion.estimate(
            layout, transform: { $0 }, method: methods[controlSubgroupMethod], options: settings, cancellation: {}).sigma
        guard sigma > 0 else { return [] }
        var rows = IndexSet()
        for group in groups where !group.values.isEmpty {
            let shifted = origin == 0 ? group.values : group.values.map { $0 - origin }
            let mean = try Statistics.center(shifted)
            let sd = sigma / sqrt(Double(group.values.count))
            let limits = try ControlCharts.limits(center, sd, 3, origin: origin)
            if ControlCharts.outside(mean, limits, sd: sigma, width: 3, residual: .init(shifted, mean: mean),
                                     centerResidual: residual) {
                rows.insert(integersIn: group.firstRow..<min(group.firstRow + parameters.size, data.count))
            }
        }
        return rows
    }
}

extension Column {
    private var nativeFormat: [String: Any]? {
        minitabConditionalFormat.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    public var conditionalFormats: [WorksheetConditionalFormat] {
        (nativeFormat?["ConditionalFormats"] as? [[String: Any]] ?? []).compactMap(WorksheetConditionalFormat.init(native:))
    }

    public var managedConditionalFormats: [WorksheetConditionalFormat.ManagedRule] {
        let records = nativeFormat?["ConditionalFormats"] as? [[String: Any]] ?? []
        return records.enumerated().reversed().map { index, record in
            let value = record["Value"] as? [String: Any]
            let title: String
            if let rule = WorksheetConditionalFormat(native: record) {
                let arguments = rule.values.prefix(4).map { String($0.text.prefix(64)) }.joined(separator: ", ")
                let suffix = rule.values.count > 4 ? ", …" : ""
                title = arguments.isEmpty ? rule.criterion.title : "\(rule.criterion.title) (\(arguments)\(suffix))"
            } else if let key = record["Key"] as? Int {
                title = "Правило Minitab (тип \(key))"
            } else {
                title = "Правило Minitab"
            }
            return .init(id: index, title: title, style: value.map(WorksheetConditionalFormat.Style.init))
        }
    }

    public mutating func replaceConditionalFormatRules(_ ordered: [WorksheetConditionalFormat.ManagedRule], basedOn original: Column) throws {
        guard id == original.id, kind == original.kind, minitabConditionalFormat == original.minitabConditionalFormat else {
            throw SigmaError.invalid("Правила столбца «\(name)» изменились. Откройте управление правилами заново.")
        }
        guard ordered != original.managedConditionalFormats else { return }
        guard var object = nativeFormat, let records = object["ConditionalFormats"] as? [[String: Any]],
              Set(ordered.map(\.id)).count == ordered.count, ordered.allSatisfy({ records.indices.contains($0.id) }) else {
            throw WorkbookReading.archiveError
        }
        let validity = object["Valid"] as? [Bool] ?? Array(repeating: true, count: records.count)
        guard validity.count == records.count else { throw WorkbookReading.archiveError }
        guard !ordered.isEmpty else {
            minitabConditionalFormat = nil
            return
        }
        // Native records use creation order. The manager shows the highest priority first.
        object["ConditionalFormats"] = ordered.reversed().map { rule in
            var record = records[rule.id]
            if let style = rule.style, var value = record["Value"] as? [String: Any],
               style != WorksheetConditionalFormat.Style(value) {
                style.write(into: &value)
                record["Value"] = value
            }
            return record
        }
        object["Valid"] = ordered.reversed().map { validity[$0.id] }
        minitabConditionalFormat = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }

    public mutating func addConditionalFormat(_ rule: WorksheetConditionalFormat) throws {
        guard id.first == "C", let number = Int(id.dropFirst()), (1...2048).contains(number) else {
            throw SigmaError.invalid("Выберите столбец для условного форматирования.")
        }
        var object = nativeFormat ?? ["ClassId": 0, "Class_Version": [1, 2], "ColumnId": number]
        var rules = object["ConditionalFormats"] as? [[String: Any]] ?? []
        var valid = object["Valid"] as? [Bool] ?? Array(repeating: true, count: rules.count)
        guard valid.count == rules.count else { throw WorkbookReading.archiveError }
        let encoded = try rule.native(for: kind)
        try rule.validateControlData(self)
        rules.append(encoded)
        valid.append(true)
        object["ConditionalFormats"] = rules
        object["Valid"] = valid
        minitabConditionalFormat = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }

    public func conditionalFormatting(now: Date = Date(), diagnostics: WorksheetModelDiagnostics? = nil,
                                      cancellation: () throws -> Void = {}) rethrows
        -> [Int: WorksheetConditionalFormat] {
        let rules = conditionalFormats
        guard !rules.isEmpty else { return [:] }
        let end = dataRowCount
        var result: [Int: WorksheetConditionalFormat] = [:]
        let hasRanks = rules.contains { $0.criterion.isRanked }
        let hasOutliers = rules.contains { $0.criterion == .outlier }
        var numeric = hasRanks || hasOutliers ? values.prefix(end).compactMap(\.number) : []
        let ranked = hasRanks ? numeric.sorted() : []
        var origin = 0.0
        if hasOutliers, let minimum = numeric.min(), let maximum = numeric.max() {
            origin = Statistics.origin(minimum: minimum, maximum: maximum)
            if origin != 0 {
                for index in numeric.indices {
                    if index.isMultiple(of: 1024) { try cancellation() }
                    numeric[index] -= origin
                }
            }
        }
        var frequencies: [Cell: Int] = [:]
        var observations = 0
        if rules.contains(where: { $0.criterion.isFrequency }) {
            for row in 0..<end {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard values[row] != .missing else { continue }
                frequencies[values[row], default: 0] += 1
                observations += 1
            }
        }
        let orderedFrequencies = frequencies.values.sorted()
        for rule in rules {
            let criterion = rule.criterion
            if criterion.usesModel {
                guard let diagnostics else { continue }
                let limit = rule.values.first?.number ?? 2
                for (index, observation) in diagnostics.observations.enumerated() {
                    if index.isMultiple(of: 1024) { try cancellation() }
                    guard observation.row > 0, observation.row <= end else { continue }
                    let row = observation.row - 1
                    guard values[row].number != nil else { continue }
                    if criterion == .largeResidual {
                        if observation.standardizedResidual.map({ abs($0) > limit }) == true { result[row] = rule }
                    } else if observation.leverage > diagnostics.leverageLimit {
                        result[row] = rule
                    }
                }
                continue
            }
            if criterion == .control {
                try cancellation()
                for row in (try? rule.controlRows(in: self)) ?? [] {
                    if row.isMultiple(of: 1024) { try cancellation() }
                    result[row] = rule
                }
                continue
            }
            if criterion.isFrequency {
                guard let argument = rule.values.first?.number.flatMap(Int.init(exactly:)),
                      (1...(criterion.isPercentage ? 100 : WorkbookReading.maxCells)).contains(argument) else { continue }
                var cumulative = 0
                var cutoff = 0
                for position in orderedFrequencies.indices {
                    if position.isMultiple(of: 1024) { try cancellation() }
                    let index = criterion.isUpperRank ? orderedFrequencies.count - 1 - position : position
                    cutoff = orderedFrequencies[index]
                    cumulative += cutoff
                    if criterion.isPercentage ? cumulative * 100 >= observations * argument : position + 1 >= argument { break }
                }
                for row in 0..<end {
                    if row.isMultiple(of: 1024) { try cancellation() }
                    guard let frequency = frequencies[values[row]] else { continue }
                    if criterion.isUpperRank ? frequency >= cutoff : frequency <= cutoff { result[row] = rule }
                }
                continue
            }
            let allowed = Set(rule.values)
            let limits = rule.outlierLimits(numeric) ?? rule.dateLimits(now: now, calendar: .current)
            var threshold: Double?
            if criterion.isRanked, let argument = rule.values.first?.number.flatMap(Int.init(exactly:)),
               (1...WorkbookReading.maxCells).contains(argument) {
                let count = criterion.isPercentage ? ranked.count * argument / 100 : min(argument, ranked.count)
                if count > 0, count <= ranked.count { threshold = criterion.isUpperRank ? ranked[ranked.count - count] : ranked[count - 1] }
            }
            for row in 0..<end {
                if row.isMultiple(of: 1024) { try cancellation() }
                if rule.matches(in: self, at: row, allowed: allowed, limits: limits,
                                threshold: threshold, outlierOrigin: origin) { result[row] = rule }
            }
        }
        return result
    }
}

public struct WorksheetModelDiagnostics: Sendable {
    let observations: [RegressionObservation]
    let leverageLimit: Double
}

extension Worksheet {
    private func conditionalFormattingModel(for response: Column, models: [AnalysisRun])
        -> (run: AnalysisRun, model: LinearRegressionModel)? {
        for run in models.reversed() where run.worksheetID == id {
            guard let fit = run.predictionFit else { continue }
            let identity = fit.responseIdentity
            guard identity.id.map({ $0 == response.id })
                    ?? (identity.name.caseInsensitiveCompare(response.name) == .orderedSame) else { continue }
            guard run.worksheetRevision == dataRevision, case .linear(let model, _) = fit,
                  model.variabilityCountsColumnID == nil else { return nil }
            return (run, model)
        }
        return nil
    }

    public func hasConditionalFormattingModel(for response: Column, models: [AnalysisRun]) -> Bool {
        conditionalFormattingModel(for: response, models: models) != nil
    }

    public func conditionalFormattingDiagnostics(for response: Column, models: [AnalysisRun],
                                                 cancellation: () throws -> Void) rethrows -> WorksheetModelDiagnostics? {
        guard response.conditionalFormats.contains(where: { $0.criterion.usesModel }),
              let (run, model) = conditionalFormattingModel(for: response, models: models) else { return nil }
        let observations: [RegressionObservation]
        if let fit = run.regression ?? run.factorialAnalysis?.fit {
            observations = fit.observations
        } else if let record = run.minitabLinearRegressionRecord ?? run.minitabResponseSurfaceRecord,
                  let rows = MinitabStoredModel.diagnosticRows(from: record, rowCount: rowCount),
                  let restored = try model.worksheetDiagnostics(response: response, in: self, rows: rows, cancellation: cancellation) {
            observations = restored
        } else {
            return nil
        }
        guard !observations.isEmpty else { return nil }
        return WorksheetModelDiagnostics(observations: observations, leverageLimit:
            min(0.99, 3 * Double(model.diagnosticParameterCount) / Double(observations.count)))
    }
}
