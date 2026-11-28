import Foundation

extension ARIMA {
    static func logLikelihood(_ series: [Double], fit: Fitted, orders: Orders, cancellation: () throws -> Void) throws -> Double {
        let arEnd = orders.ar, seasonalAREnd = arEnd + orders.seasonalAR
        let maEnd = seasonalAREnd + orders.ma, seasonalMAEnd = maEnd + orders.seasonalMA
        let season = max(1, orders.period)
        let ar = likelihoodPolynomial(fit.parameters[..<arEnd], seasonal: fit.parameters[arEnd..<seasonalAREnd], period: season)
        let ma = likelihoodPolynomial(fit.parameters[seasonalAREnd..<maEnd], seasonal: fit.parameters[maEnd..<seasonalMAEnd], period: season)
        let dimension = max(ar.count - 1, ma.count)
        let noise = ma + Array(repeating: 0.0, count: dimension - ma.count)
        let sparseAR = (0..<dimension).map { index in index + 1 < ar.count ? -ar[index + 1] : 0 }
        var covariance = MixedMatrix(column: noise).multiply(MixedMatrix(column: noise), transposeOther: true)
        var transition = MixedMatrix(rows: dimension, columns: dimension)
        for index in 0..<dimension {
            transition[index, 0] = sparseAR[index]
            if index + 1 < dimension { transition[index, index + 1] = 1 }
        }
        // The stationary covariance is the convergent sum of T^k G Gᵀ (Tᵀ)^k.
        for _ in 0..<32 {
            try cancellation()
            let extra = transition.multiply(covariance).multiply(transition, transposeOther: true)
            guard extra.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            let largest = extra.values.lazy.map { abs($0) }.max() ?? 0
            for col in 0..<dimension {
                for row in 0..<dimension { covariance[row, col] += extra[row, col] }
            }
            if largest <= 1e-14 * max(1, covariance[0, 0]) { break }
            transition = transition.multiply(transition)
        }

        let scale = series.lazy.map { abs($0 - fit.mean) }.max() ?? 0
        guard scale.isFinite, scale > 0 else { throw Statistics.rangeError }
        var state = Array(repeating: 0.0, count: dimension)
        var next = state
        var gain = state
        var stable = false
        var total = 0.0, logDeterminant = 0.0
        for (index, value) in series.enumerated() {
            if index.isMultiple(of: 1_024) { try cancellation() }
            let variance = covariance[0, 0]
            guard variance.isFinite, variance > 0 else { throw Statistics.rangeError }
            let y = (value - fit.mean) / scale
            let error = y - state[0]
            total += error * error / variance
            logDeterminant += log(variance)
            if !stable {
                for i in 0..<dimension { gain[i] = covariance[i, 0] / variance }
                // Conditioning on the observed first state leaves its covariance row and column zero.
                var shift = 0.0
                for col in 0..<dimension {
                    for row in 0..<dimension {
                        let remaining = row + 1 < dimension && col + 1 < dimension
                            ? covariance[row + 1, col + 1] - variance * gain[row + 1] * gain[col + 1] : 0
                        let updated = noise[row] * noise[col] + remaining
                        shift = max(shift, abs(updated - covariance[row, col]))
                        covariance[row, col] = updated
                    }
                }
                stable = shift <= 1e-13 * max(1, variance)
            }
            for i in 0..<dimension {
                let remainder = i + 1 < dimension ? state[i + 1] + gain[i + 1] * error : 0
                next[i] = sparseAR[i] * y + remainder
            }
            swap(&state, &next)
        }
        let n = Double(series.count)
        let result = -0.5 * (n * (log(2 * Double.pi) + 1 + log(total / n) + 2 * log(scale)) + logDeterminant)
        guard result.isFinite else { throw Statistics.rangeError }
        return result
    }

    private static func likelihoodPolynomial(_ regular: ArraySlice<Double>, seasonal: ArraySlice<Double>, period: Int) -> [Double] {
        var result = [1.0] + Array(repeating: 0.0, count: regular.count + seasonal.count * period)
        for (index, term) in regular.enumerated() { result[index + 1] -= term }
        for (index, term) in seasonal.enumerated() {
            let lag = (index + 1) * period
            result[lag] -= term
            // Minitab adds cross products in its signed coefficient vector used for scoring.
            for (i, other) in regular.enumerated() { result[lag + i + 1] -= term * other }
        }
        return result
    }
}
