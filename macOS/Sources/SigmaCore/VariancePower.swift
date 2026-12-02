import Foundation

extension TestPower {
    struct VarianceOptions {
        enum Test { case levene, fisher, bonett(Double) }
        var standardDeviation = false
        var test = Test.levene

        var units: String { standardDeviation ? "Отношение стандартных отклонений" : "Отношение дисперсий" }
        var testName: String {
            switch test {
            case .levene: "Критерий Левена"
            case .fisher: "F-тест"
            case .bonett(let kurtosis): "Метод Бонетта · куртозис = " + Cell.number(kurtosis).text
            }
        }

        func power(oneSample: Bool, size: Int, ratio: Double, alphaTail: Double, alternative: Alternative,
                   critical: inout [Int: (Double, Double)]) throws -> Double {
            let df = Double(size - 1)
            let variance = standardDeviation ? ratio * ratio : ratio
            let sd = standardDeviation ? ratio : sqrt(ratio)
            let limits: (Double, Double)
            if let cached = critical[size] {
                limits = cached
            } else {
                if oneSample {
                    limits = try (ChiSquare.quantile(alphaTail, df: df), ChiSquare.quantile(alphaTail, df: df, upperTail: true))
                } else {
                    switch test {
                    case .levene:
                        let t = try StudentT.inverseSurvival(alphaTail, df: 2 * df)
                        limits = (-t, t)
                    case .fisher:
                        let lo = try ContinuousDistribution.fisher.calculate("INVCDF", x: alphaTail, first: df, second: df, third: 0)
                        limits = (lo, 1 / lo)
                    case .bonett:
                        let z = -Statistics.normalQuantile(alphaTail)
                        limits = (-z, z)
                    }
                }
                critical[size] = limits
            }
            let lower: Double, upper: Double
            if oneSample {
                lower = try ChiSquare.gammaTails(limits.0 / variance / 2, shape: df / 2).lower
                upper = try ChiSquare.gammaTails(limits.1 / variance / 2, shape: df / 2).upper
            } else {
                switch test {
                case .fisher:
                    lower = try Statistics.fSurvival(variance / limits.0, numeratorDF: df, denominatorDF: df)
                    upper = try Statistics.fSurvival(limits.1 / variance, numeratorDF: df, denominatorDF: df)
                case .levene, .bonett:
                    let delta: Double
                    if case .bonett(let kurtosis) = test {
                        let se = sqrt((2 * (kurtosis - 1) + 6 / Double(size)) / df)
                        delta = 2 * log(sd) / se
                    } else {
                        // Both groups have size n. Use the reciprocal above one to retain the finite limiting power.
                        let r = sd > 1 ? 1 / sd : sd
                        let magnitude = (1 - r) * sqrt(Double(size) / ((.pi / 2 - 1) * (1 + r * r)))
                        delta = sd > 1 ? magnitude : -magnitude
                    }
                    lower = erfc((delta - limits.0) / sqrt(2)) / 2
                    upper = erfc((limits.1 - delta) / sqrt(2)) / 2
                }
            }
            switch alternative {
            case .less: return lower
            case .greater: return upper
            case .twoSided: return min(1, lower + upper)
            }
        }
    }
}
