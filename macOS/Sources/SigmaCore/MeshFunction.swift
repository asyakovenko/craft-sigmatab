import Foundation

public enum MeshFunction: String, CaseIterable, Sendable {
    case normal = "BVNORMAL"
    case bowl = "BOWL", cone = "CONE", cowboyHat = "COWBOYHAT", eggCarton = "EGGCARTON"
    case hemisphere = "HEMISPHERE"
    case hillAndDale = "HILLANDDALE", saddle = "SADDLE", wave = "WAVE"

    public var title: String {
        switch self {
        case .normal: "Двумерное нормальное распределение"
        case .hemisphere: "Полусфера"
        case .bowl: "Чаша"
        case .cone: "Конус"
        case .cowboyHat: "Ковбойская шляпа"
        case .eggCarton: "Яичный лоток"
        case .hillAndDale: "Холмы и долины"
        case .saddle: "Седло"
        case .wave: "Волна"
        }
    }

    public var defaults: [Double] {
        switch self {
        case .normal: [0, 1, 0, 1, 0]
        case .hemisphere: [1, 1, 1, 1]
        default: [1, 1, 1]
        }
    }

    func accepts(_ p: [Double]) -> Bool {
        guard p.count == defaults.count, p.allSatisfy(\.isFinite) else { return false }
        if self == .normal { return p[1] != 0 && p[3] != 0 && abs(p[4]) < 1 }
        return p.allSatisfy { $0 != 0 }
    }

    func value(x: Double, y: Double, parameters p: [Double]) -> Double {
        let c = p[2]
        let u = self == .normal ? (x - p[0]) / p[1] : x / p[0]
        let v = self == .normal ? (y - p[2]) / p[3] : y / p[1]
        switch self {
        case .normal:
            let rho = p[4], variance = 1 - rho*rho
            // USERFUNC.MAC in Minitab 22.6 uses this five-decimal value of pi.
            return exp(-(u*u - 2*rho*u*v + v*v) / (2*variance)) / (2 * 3.14159 * p[1] * p[3] * sqrt(variance))
        case .hemisphere: return c * sqrt(max(0, p[3]*p[3] - u*u - v*v))
        case .bowl: return (u*u + v*v) / c
        case .cone: return c * hypot(u, v)
        case .cowboyHat: return sin(hypot(u, v)) / c
        case .eggCarton: return (sin(u) * cos(u) + sin(v) * cos(v)) / c
        case .hillAndDale: return (sin(u) + cos(v)) / c
        case .saddle: return (u*u - v*v) / c
        case .wave: return sin(u + v) / c
        }
    }
}
