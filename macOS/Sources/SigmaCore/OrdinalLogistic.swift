import Foundation

public enum OrdinalLogistic {
    public static let title = "Порядковая логистическая регрессия"

    struct Result {
        let beta: [Double]
        let covariance: MixedMatrix
        let probabilities: [[Double]]
        let likelihood: [Double]
        let pearson: Double
        let deviance: Double
        let nullLikelihood: Double
    }

    static func association(counts: [[Double]], probabilities: [[Double]], cancellation: () throws -> Void)
        throws -> (concordant: Double, discordant: Double, tied: Double) {
        var cumulative = Array(repeating: 0.0, count: counts.count)
        var remaining = counts.map { $0.reduce(0,+) }
        var concordant = 0.0, discordant = 0.0, tied = 0.0
        for k in counts[0].indices.dropLast() {
            try cancellation()
            for i in counts.indices {
                cumulative[i] += probabilities[i][k]
                remaining[i] -= counts[i][k]
            }
            let sorted = counts.indices.sorted { cumulative[$0] < cumulative[$1] }
            // MtbCore groups predictions from the first value in each bin.
            let width = 0.002 * cumulative[sorted.last!]
            var upper = -Double.infinity, previousLower = 0.0, previousHigher = 0.0
            var lower = 0.0, higher = 0.0
            func finishBin() {
                concordant += lower * previousHigher
                discordant += higher * previousLower
                tied += lower * higher
                previousLower += lower
                previousHigher += higher
                lower = 0
                higher = 0
            }
            for i in sorted {
                if cumulative[i] > upper {
                    finishBin()
                    upper = cumulative[i] + width
                }
                lower += counts[i][k]
                higher += remaining[i]
            }
            finishBin()
        }
        guard (concordant + discordant + tied).isFinite else { throw Statistics.rangeError }
        return (concordant,discordant,tied)
    }

    static func independentColumns(_ x: [[Double]], weights: [Double], tolerance: Double,
                                   cancellation: () throws -> Void) throws -> [Int] {
        guard let width = x.first?.count, tolerance > 0, tolerance < 1 else { throw Statistics.rangeError }
        let total = weights.reduce(0,+), roots = weights.map { sqrt($0/total) }
        var basis = [[Double]](), retained = [Int]()
        for j in 0..<width {
            try cancellation()
            let mean = x.indices.reduce(0) { $0 + (weights[$1]/total)*x[$1][j] }
            var vector = x.indices.map { (x[$0][j]-mean)*roots[$0] }
            let norm = sqrt(LinearRegression.dot(vector,vector))
            guard norm > 0, norm >= abs(mean)*sqrt(tolerance) else { continue }
            for i in vector.indices { vector[i] /= norm }
            for axis in basis {
                let projection = LinearRegression.dot(vector,axis)
                for i in vector.indices { vector[i] -= axis[i]*projection }
            }
            let residual = LinearRegression.dot(vector,vector)
            if residual >= tolerance {
                retained.append(j)
                basis.append(vector.map { $0/sqrt(residual) })
            }
        }
        guard !retained.isEmpty else { throw LikelihoodRegression.dependent }
        return retained
    }

    // One row per covariate pattern, one count per ordered category.
    static func fit(x: [[Double]], counts: [[Double]], link: BinaryLogistic.Link, start: [Double]?,
                    iterations: Int, tolerance: (Double,Double), cancellation: () throws -> Void) throws -> Result {
        guard let p = x.first?.count, let levels = counts.first?.count, levels >= 2, p > 0, x.count == counts.count,
              iterations > 0, tolerance.0 > 0, tolerance.1 > 0 else { throw Statistics.rangeError }
        let thresholds = levels-1, size = thresholds+p
        guard size <= WorkbookReading.maxCells/size, x.count <= WorkbookReading.maxCells/levels else { throw Statistics.rangeError }
        let n = counts.map { $0.reduce(0,+) }, total = n.reduce(0,+)
        let totals = (0..<levels).map { j in counts.reduce(0) { $0+$1[j] } }
        guard total > Double(size), totals.allSatisfy({ $0 > 0 }) else { throw Statistics.rangeError }
        var centers = [Double](), scales = [Double](), z = x
        for j in 0..<p {
            let center = x.indices.reduce(0) { $0 + x[$1][j]*n[$1]/total }
            let s = sqrt(x.indices.reduce(0) { $0 + pow(x[$1][j]-center,2)*n[$1]/total })
            guard s > 0, s.isFinite else { throw LikelihoodRegression.dependent }
            centers.append(center); scales.append(s)
            for i in z.indices { z[i][j] = (x[i][j]-center)/s }
        }
        var transform = MixedMatrix.identity(size)
        for j in 0..<p {
            transform[thresholds+j,thresholds+j] = 1/scales[j]
            for k in 0..<thresholds { transform[k,thresholds+j] = -centers[j]/scales[j] }
        }
        var beta = [Double](), cum = 0.0
        for k in 0..<thresholds {
            cum += totals[k]
            beta.append(link.intercept(events:cum,others:total-cum))
        }
        beta += Array(repeating:0,count:p)
        if let start {
            guard start.count == size, let scaled = transform.solve(start) else { throw SigmaError.invalid("Проверьте число начальных коэффициентов.") }
            beta = scaled
        }
        func evaluate(_ b: [Double], derivatives: Bool) throws -> (Double,[[Double]],[Double],MixedMatrix)? {
            guard (1..<thresholds).allSatisfy({ b[$0] > b[$0-1] }) else { return nil }
            var ll = 0.0, probs = [[Double]](), score = Array(repeating:0.0,count:size)
            var info = MixedMatrix(rows:derivatives ? size : 0,columns:derivatives ? size : 0)
            for i in x.indices {
                try cancellation()
                var shift = 0.0
                for j in 0..<p { shift += z[i][j]*b[thresholds+j] }
                let g = (0..<thresholds).map { link.evaluate(b[$0]+shift) }
                var prob = [Double]()
                for k in 0..<levels {
                    let prev = k == 0 ? nil : g[k-1], next = k == thresholds ? nil : g[k]
                    let mass: Double
                    if let prev, let next {
                        mass = next.probability <= 0.5 ? next.probability*(-expm1(next.eventLoss-prev.eventLoss))
                            : prev.complement*(-expm1(prev.otherLoss-next.otherLoss))
                    } else { mass = next?.probability ?? prev!.complement }
                    guard mass.isFinite, mass > 0 else { return nil }
                    prob.append(mass)
                    ll += counts[i][k]*log(mass)
                    if derivatives {
                        var d = Array(repeating:0.0,count:size)
                        if let prev { d[k-1] = -prev.slope }
                        if let next { d[k] = next.slope }
                        let change = (next?.slope ?? 0)-(prev?.slope ?? 0)
                        for j in 0..<p { d[thresholds+j] = change*z[i][j] }
                        for j in 0..<size where d[j] != 0 {
                            score[j] += counts[i][k]*(d[j]/mass)
                            for l in 0...j { info[j,l] += n[i]*(d[j]/mass)*d[l] }
                        }
                    }
                }
                probs.append(prob)
            }
            if derivatives { for j in 0..<size { for l in 0..<j { info[l,j] = info[j,l] } } }
            return (ll,probs,score,info)
        }
        let null = totals.reduce(0) { $0 + $1*log($1/total) }
        var history = [Double]()
        for _ in 0..<iterations {
            guard let (ll,_,score,info) = try evaluate(beta,derivatives:true),
                  let inverse = info.inversePositiveDefinite(relativePivotTolerance:1e-10)?.matrix else { throw LikelihoodRegression.dependent }
            if history.isEmpty { history.append(ll) }
            let step = inverse.multiply(.init(column:score)).values
            var fraction = 1.0, advanced = false
            for _ in 0..<40 {
                let next = zip(beta,step).map { $0+fraction*$1 }
                if let (value,prob,_,_) = try evaluate(next,derivatives:false), value >= ll-1e-12*max(1,abs(ll)) {
                    history.append(value)
                    let natural = transform.multiply(.init(column:next)).values
                    let delta = transform.multiply(.init(column:step)).values
                    let small = natural.indices.allSatisfy { abs(fraction*delta[$0]) <= tolerance.1*max(1,abs(natural[$0])) }
                    if small && abs(value-ll) <= tolerance.0 {
                        var pearson = 0.0, deviance = 0.0
                        for i in counts.indices { for k in 0..<levels {
                            let expected = n[i]*prob[i][k], observed = counts[i][k]
                            pearson += pow(observed-expected,2)/expected
                            if observed > 0 { deviance += 2*observed*log(observed/expected) }
                        } }
                        return Result(beta:natural,covariance:transform.multiply(inverse).multiply(transform,transposeOther:true),
                                      probabilities:prob,likelihood:history,pearson:pearson,deviance:max(0,deviance),nullLikelihood:null)
                    }
                    beta = next; advanced = true
                    break
                }
                fraction *= 0.5
            }
            if !advanced { break }
        }
        throw SigmaError.invalid("Порядковая логистическая регрессия не сошлась. Проверьте модель, начальные значения и число итераций.")
    }
}
