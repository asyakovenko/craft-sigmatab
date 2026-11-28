import Foundation

extension CoxRegression {
    struct Observation {
        let source: Int
        let start: Double
        let end: Double
        let event: Bool
        let stratum: [Cell]
        let subject: Cell?
        let cluster: Cell?
    }

    struct RiskSets {
        struct Events {
            let time: Double
            let rows: [Int]
        }

        struct Stratum {
            let name: [Cell]
            let entries: [Int]
            let exits: [Int]
            let events: [Events]
        }

        struct Jump {
            let time: Double
            let atRisk: Int
            let events: Int
            let baseline: Double
            let variance: Double
            let baselineCenter: [Double]
            let hazard: Double
            let center: [Double]
            let tiedHazard: Double
            let tiedCenter: [Double]
            let eventCenter: [Double]
        }

        struct Trace {
            let stratum: Stratum
            let offset: Double
            let jumps: [Jump]
        }

        struct Evaluation {
            var logLikelihood: Double
            var score: [Double]
            var information: MixedMatrix
            var eta: [Double]
            var traces: [Trace]
        }

        struct Influence {
            let expected: Double
            let score: [Double]
            let schoenfeld: [Double]?
        }

        private struct Moments {
            var mass = 0.0
            var mean: [Double]
            var cross: MixedMatrix

            init(_ size: Int) {
                mean = Array(repeating: 0, count: size)
                cross = MixedMatrix(rows: size, columns: size)
            }

            mutating func add(_ row: [Double], weight: Double, information: Bool) {
                mass += weight
                for column in row.indices {
                    let product = weight * row[column]
                    mean[column] += product
                    if information {
                        for i in column..<row.count { cross[i, column] += product * row[i] }
                    }
                }
            }
        }

        let rows: [Observation]
        let x: [[Double]]
        let strata: [Stratum]
        let ties: Ties

        init(rows: [Observation], x: [[Double]], ties: Ties) {
            self.rows = rows
            self.x = x
            self.ties = ties
            let groups = Dictionary(grouping: rows.indices, by: { rows[$0].stratum })
            strata = groups.keys.sorted(by: { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }).map { key in
                let indices = groups[key]!
                let entries = indices.sorted { rows[$0].start < rows[$1].start }
                let exits = indices.sorted { rows[$0].end < rows[$1].end }
                var times: [Double] = [], events: [[Int]] = []
                for i in exits where rows[i].event {
                    if times.last != rows[i].end { times.append(rows[i].end); events.append([]) }
                    events[events.count - 1].append(i)
                }
                return Stratum(name: key, entries: entries, exits: exits, events: zip(times, events).map(Events.init))
            }
        }

        func evaluate(_ beta: [Double], trace: Bool = false, cancellation: () throws -> Void) throws -> Evaluation? {
            let p = beta.count
            let eta = x.map { LinearRegression.dot($0, beta) }
            guard eta.allSatisfy(\.isFinite) else { return nil }
            var result = Evaluation(logLikelihood: 0, score: Array(repeating: 0, count: p),
                                    information: MixedMatrix(rows: p, columns: p), eta: eta, traces: [])
            for stratum in strata {
                try cancellation()
                let offset = stratum.entries.map { eta[$0] }.max() ?? 0
                var risk = Moments(p), entering = 0, exiting = 0
                var jumps: [Jump] = []
                for (position, event) in stratum.events.enumerated() {
                    if position.isMultiple(of: 64) { try cancellation() }
                    while entering < stratum.entries.count, rows[stratum.entries[entering]].start < event.time {
                        let index = stratum.entries[entering]
                        risk.add(x[index], weight: exp(eta[index] - offset), information: true)
                        entering += 1
                    }
                    let beforeRemoval = risk.mass
                    while exiting < stratum.exits.count, rows[stratum.exits[exiting]].end < event.time {
                        let index = stratum.exits[exiting]
                        risk.add(x[index], weight: -exp(eta[index] - offset), information: true)
                        exiting += 1
                    }
                    // Rebuild after a large cancellation in the running risk-set sums.
                    if risk.mass < max(Double.leastNormalMagnitude, beforeRemoval * 1e-7) {
                        risk = Moments(p)
                        for index in stratum.entries.prefix(entering) where rows[index].end >= event.time {
                            risk.add(x[index], weight: exp(eta[index] - offset), information: true)
                        }
                    }
                    guard risk.mass > 0 else { return nil }
                    var failures = Moments(p)
                    for index in event.rows {
                        result.logLikelihood += eta[index] - offset
                        for i in 0..<p { result.score[i] += x[index][i] }
                        if ties == .efron && event.rows.count > 1 {
                            failures.add(x[index], weight: exp(eta[index] - offset), information: true)
                        }
                    }
                    let number = event.rows.count
                    let efron = ties == .efron && number > 1
                    let count = efron ? number : 1
                    let multiplicity = efron ? 1.0 : Double(number)
                    var hazard = 0.0, tiedHazard = 0.0
                    var center = Array(repeating: 0.0, count: p), tiedCenter = center, eventCenter = center
                    for tie in 0..<count {
                        let fraction = Double(tie) / Double(number)
                        let total = risk.mass - fraction * failures.mass
                        guard total > 0, total.isFinite else { return nil }
                        result.logLikelihood -= multiplicity * log(total)
                        let means = (0..<p).map { (risk.mean[$0] - fraction * failures.mean[$0]) / total }
                        for j in 0..<p {
                            result.score[j] -= multiplicity * means[j]
                            for i in j..<p {
                                let second = (risk.cross[i, j] - fraction * failures.cross[i, j]) / total
                                result.information[i, j] += multiplicity * (second - means[i] * means[j])
                            }
                        }
                        if trace {
                            let increment = multiplicity / total
                            hazard += increment
                            tiedHazard += fraction * increment
                            for i in 0..<p {
                                center[i] += means[i] * increment
                                tiedCenter[i] += means[i] * fraction * increment
                                eventCenter[i] += means[i] / Double(count)
                            }
                        }
                    }
                    if trace {
                        let baseline = Double(number) / risk.mass
                        jumps.append(Jump(time: event.time, atRisk: entering - exiting, events: number,
                                          baseline: baseline, variance: baseline / risk.mass,
                                          baselineCenter: risk.mean.map { baseline * $0 / risk.mass },
                                          hazard: hazard, center: center, tiedHazard: tiedHazard,
                                          tiedCenter: tiedCenter, eventCenter: eventCenter))
                    }
                }
                if trace { result.traces.append(Trace(stratum: stratum, offset: offset, jumps: jumps)) }
            }
            guard result.logLikelihood.isFinite, result.score.allSatisfy(\.isFinite),
                  result.information.values.allSatisfy(\.isFinite) else { return nil }
            return result
        }

        func influence(_ evaluation: Evaluation, cancellation: () throws -> Void) throws -> [Influence] {
            let p = evaluation.score.count
            let zeros = Array(repeating: 0.0, count: p)
            var output = Array(repeating: Influence(expected: 0, score: zeros, schoenfeld: nil), count: rows.count)
            for trace in evaluation.traces {
                var cumulativeHazard = [0.0], cumulativeCenter = [zeros]
                for jump in trace.jumps {
                    cumulativeHazard.append(cumulativeHazard.last! + jump.hazard)
                    cumulativeCenter.append(zip(cumulativeCenter.last!, jump.center).map(+))
                }
                func upperIndex(_ time: Double) -> Int {
                    var low = 0, high = trace.jumps.count
                    while low < high {
                        let mid = (low + high) / 2
                        if trace.jumps[mid].time <= time { low = mid + 1 }
                        else { high = mid }
                    }
                    return low
                }
                for (position, i) in trace.stratum.entries.enumerated() {
                    if position.isMultiple(of: 128) { try cancellation() }
                    let first = upperIndex(rows[i].start), last = upperIndex(rows[i].end)
                    guard last > first else { continue }
                    let jump = rows[i].event ? trace.jumps[last - 1] : nil
                    let weight = exp(evaluation.eta[i] - trace.offset)
                    let expected = weight * max(0, cumulativeHazard[last] - cumulativeHazard[first] - (jump?.tiedHazard ?? 0))
                    let schoenfeld = jump.map { zip(x[i], $0.eventCenter).map(-) }
                    let score = (0..<p).map { j in
                        let center = cumulativeCenter[last][j] - cumulativeCenter[first][j] - (jump?.tiedCenter[j] ?? 0)
                        return (schoenfeld?[j] ?? 0) - expected * x[i][j] + weight * center
                    }
                    guard expected.isFinite, score.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                    output[i] = Influence(expected: expected, score: score, schoenfeld: schoenfeld)
                }
            }
            return output
        }
    }
}
