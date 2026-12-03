import Foundation

public enum NominalLogistic {
    public static let title = "Номинальная логистическая регрессия"

    // Category zero is the reference. Each remaining category has its own intercept and slopes.
    static func fit(x: [[Double]], counts: [[Double]], start: [Double]?, iterations: Int,
                    tolerance: (Double,Double), cancellation: () throws -> Void) throws -> OrdinalLogistic.Result {
        let width = x[0].count + 1, logits = counts[0].count - 1, size = width * logits
        guard size > 0, size <= WorkbookReading.maxCells/size, tolerance.0 > 0, tolerance.1 > 0 else { throw Statistics.rangeError }
        let trials = counts.map { $0.reduce(0,+) }, total = trials.reduce(0,+)
        let totals = (0...logits).map { k in counts.reduce(0) { $0+$1[k] } }
        var z = x.map { [1.0] + $0 }, transform = MixedMatrix.identity(size)
        for j in 1..<width {
            let mean = x.indices.reduce(0) { $0 + (trials[$1]/total)*x[$1][j-1] }
            let scale = sqrt(x.indices.reduce(0) { $0 + (trials[$1]/total)*pow(x[$1][j-1]-mean,2) })
            guard scale.isFinite, scale > 0 else { throw LikelihoodRegression.dependent }
            for i in z.indices { z[i][j] = (z[i][j]-mean)/scale }
            for k in 0..<logits {
                let offset = k*width
                transform[offset,offset+j] = -mean/scale
                transform[offset+j,offset+j] = 1/scale
            }
        }
        var beta = Array(repeating:0.0,count:size)
        for k in 0..<logits { beta[k*width] = log(totals[k+1]/totals[0]) }
        if let start {
            guard start.count == size, let scaled = transform.solve(start) else { throw Statistics.rangeError }
            beta = scaled
        }
        func evaluate(_ b: [Double], derivatives: Bool) throws -> (Double,[[Double]],[Double],MixedMatrix) {
            var likelihood = 0.0, probabilities = [[Double]](), score = Array(repeating:0.0,count:size)
            var info = MixedMatrix(rows:derivatives ? size : 0,columns:derivatives ? size : 0)
            for i in z.indices {
                try cancellation()
                var eta = [0.0]
                for k in 0..<logits {
                    eta.append((0..<width).reduce(0) { $0 + b[k*width+$1]*z[i][$1] })
                }
                let largest = eta.max()!, mass = eta.map { exp($0-largest) }
                let sum = mass.reduce(0,+), p = mass.map { $0/sum }
                probabilities.append(p)
                for k in counts[i].indices where counts[i][k] > 0 {
                    likelihood += counts[i][k]*((eta[k]-largest)-log(sum))
                }
                if derivatives {
                    for a in 0..<size {
                        let k = a/width+1, v = z[i][a%width]
                        score[a] += v*(counts[i][k]-trials[i]*p[k])
                        for c in 0...a {
                            let l = c/width+1
                            info[a,c] += trials[i]*p[k]*((k == l ? 1.0 : 0.0)-p[l])*v*z[i][c%width]
                        }
                    }
                }
            }
            for a in 0..<info.rows { for c in 0..<a { info[c,a] = info[a,c] } }
            return (likelihood,probabilities,score,info)
        }
        let null = totals.reduce(0) { $0 + $1*log($1/total) }
        var history = [Double]()
        for _ in 0..<iterations {
            let (ll,_,score,info) = try evaluate(beta,derivatives:true)
            guard let inverse = info.inversePositiveDefinite(relativePivotTolerance:1e-12)?.matrix else { throw LikelihoodRegression.dependent }
            let step = inverse.multiply(.init(column:score)).values
            if history.isEmpty { history.append(ll) }
            var fraction = 1.0, advanced = false
            for _ in 0..<40 {
                let next = zip(beta,step).map { $0+fraction*$1 }
                let (newLL,prob,_,_) = try evaluate(next,derivatives:false)
                if newLL.isFinite && newLL >= ll-1e-12*max(1,abs(ll)) {
                    history.append(newLL)
                    let delta = transform.multiply(.init(column:step)).values
                    if abs(newLL-ll) < tolerance.0 && delta.allSatisfy({ abs(fraction*$0) < tolerance.1 }) {
                        var pearson = 0.0, deviance = 0.0
                        for i in counts.indices { for k in counts[i].indices {
                            let expected = trials[i]*prob[i][k], observed = counts[i][k]
                            guard expected > 0 else { throw Statistics.rangeError }
                            pearson += pow(observed-expected,2)/expected
                            if observed > 0 { deviance += 2*observed*log(observed/expected) }
                        } }
                        return .init(beta:transform.multiply(.init(column:next)).values,
                                     covariance:transform.multiply(inverse).multiply(transform,transposeOther:true),
                                     probabilities:prob,likelihood:history,pearson:pearson,deviance:max(0,deviance),nullLikelihood:null)
                    }
                    beta = next
                    advanced = true
                    break
                }
                fraction *= 0.5
            }
            if !advanced { break }
        }
        throw SigmaError.invalid("Номинальная логистическая регрессия не сошлась за заданное число итераций.")
    }
}
