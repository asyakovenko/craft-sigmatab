import Foundation

extension TaguchiAnalysis {
    public enum Storage: String, CaseIterable, Sendable {
        case ratio = "SNRATIO"
        case logDeviation = "LSTDEVS", deviation = "STDEVS"
        case mean = "MEANS", variation = "CV", slope = "SLOPES", intercept = "INTERCEPTS"
        case matrix = "XMATRIX", leverage = "HI"
        case fits = "FITS", residuals = "RESIDUALS"
        case standardizedResiduals = "SRESIDUALS", deletedResiduals = "TRESIDUALS"
        case coefficients = "COEFFICIENTS", cooksDistance = "COOK", dfits = "DFITS"

        public var title: String {
            switch self {
            case .ratio: "Отношение сигнал/шум"
            case .logDeviation: "Логарифмы стандартных отклонений"
            case .deviation: "Стандартные отклонения"
            case .mean: "Средние"
            case .variation: "Коэффициенты вариации"
            case .slope: "Наклоны"
            case .intercept: "Свободные члены"
            case .matrix: "Матрица плана линейной модели"
            case .leverage: "Рычаги"
            case .fits: "Расчётные значения"
            case .residuals: "Остатки"
            case .standardizedResiduals: "Стандартизованные остатки"
            case .deletedResiduals: "Удалённые студентизированные остатки"
            case .coefficients: "Коэффициенты модели"
            case .cooksDistance: "Расстояния Кука"
            case .dfits: "DFITS"
            }
        }

        public func isAvailable(dynamic: Bool, model: Bool) -> Bool {
            switch self {
            case .ratio, .logDeviation, .deviation: true
            case .mean, .variation: !dynamic
            case .slope, .intercept: dynamic
            default: model
            }
        }

        private var stem: String {
            switch self {
            case .ratio: "SNRA"
            case .logDeviation: "LSTD"
            case .deviation: "STDE"
            case .mean: "MEAN"
            case .variation: "CV"
            case .slope: "SLOPE"
            case .intercept: "INT"
            case .matrix: "XMAT"
            case .leverage: "HI"
            case .fits: "FITS"
            case .residuals: "RESI"
            case .standardizedResiduals: "SRES"
            case .deletedResiduals: "TRES"
            case .coefficients: "COEF"
            case .cooksDistance: "COOK"
            case .dfits: "DFIT"
            }
        }

        fileprivate func stems(for models: [Characteristic]) -> [String] {
            switch self {
            case .fits, .residuals, .standardizedResiduals, .deletedResiduals, .coefficients, .cooksDistance, .dfits:
                return models.map { characteristic in
                    let suffix: String
                    switch characteristic {
                    case .sn: suffix = "SN"
                    case .mean: suffix = "MEANS"
                    case .slope: suffix = "SLOPES"
                    case .deviation: suffix = "STDEV"
                    }
                    return stem + "_" + suffix
                }
            default:
                return [stem]
            }
        }
    }

    public static func storageCommands(_ selected: Set<Storage>, in sheet: Worksheet,
                                       dynamic: Bool, models: Set<Characteristic>) throws -> (options: [String], followup: String?) {
        let center: Characteristic = dynamic ? .slope : .mean
        let fits = [Characteristic.sn, center, .deviation].filter(models.contains)
        let variables = sheet.displayVariables
        var usedNames = Set(variables.map { $0.name.uppercased() })
        var options: [String] = []
        var followup: String?

        func nextName(_ stem: String) throws -> String {
            let last = usedNames.lazy.filter { $0.hasPrefix(stem) }
                .compactMap { Int($0.dropFirst(stem.count)) }.max() ?? 0
            let (suffix, overflow) = max(0, last).addingReportingOverflow(1)
            let name = stem + String(suffix)
            guard !overflow, name.utf16.count <= 31 else { throw Statistics.rangeError }
            usedNames.insert(name)
            return "'" + name + "'"
        }

        for output in Storage.allCases where selected.contains(output) && output.isAvailable(dynamic: dynamic, model: !fits.isEmpty) {
            let names = try output.stems(for: fits).map(nextName)
            if output == .matrix {
                let used = Set(sheet.storedMatrixIDs)
                let id = (1...(used.count + 1)).first { !used.contains($0) } ?? used.count + 1
                options.append(output.rawValue + " M\(id)")
                followup = "NAME M\(id) " + names[0] + "."
            } else {
                options.append(output.rawValue + " " + names.joined(separator: " "))
            }
        }
        return (options, followup)
    }
}
