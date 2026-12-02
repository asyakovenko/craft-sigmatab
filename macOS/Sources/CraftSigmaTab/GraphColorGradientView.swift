import SigmaCore
import SwiftUI

extension GraphColorGradient {
    var stops: [SIMD3<Double>] {
        let blue = SIMD3(0.07, 0.33, 0.57)
        let light = SIMD3(0.89, 0.91, 0.93)
        return switch self {
        case .diverging: [blue, light, SIMD3(0.71, 0.22, 0.32)]
        case .ascending: [light, blue]
        case .descending: [blue, light]
        }
    }

    var colors: [Color] { stops.map(Self.color) }

    func color(at fraction: Double) -> Color {
        Self.color(at: fraction, stops: stops)
    }

    static func color(at fraction: Double, stops: [SIMD3<Double>]) -> Color {
        let position = max(0, min(1, fraction)) * Double(stops.count - 1)
        let left = min(Int(position), stops.count - 2)
        let offset = position - Double(left)
        return Self.color(stops[left] * (1 - offset) + stops[left + 1] * offset)
    }

    private static func color(_ components: SIMD3<Double>) -> Color {
        Color(red: components.x, green: components.y, blue: components.z)
    }
}
