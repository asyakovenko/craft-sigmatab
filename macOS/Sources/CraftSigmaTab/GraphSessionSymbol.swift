import SwiftUI

enum GraphSessionSymbol {
    static func append(_ type: Int, center: CGPoint, radius: CGFloat, outline: inout Path, fill: inout Path) {
        let x = center.x, y = center.y, r = radius
        let rect = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
        if type == 0 { return }
        if !(1...30).contains(type) { fill.addEllipse(in: rect); return }
        func polygon(_ vertices: [CGPoint]) -> Path {
            var path = Path()
            path.addLines(vertices)
            path.closeSubpath()
            return path
        }
        func plus(_ path: inout Path) {
            path.move(to: CGPoint(x: x - r, y: y)); path.addLine(to: CGPoint(x: x + r, y: y))
            path.move(to: CGPoint(x: x, y: y - r)); path.addLine(to: CGPoint(x: x, y: y + r))
        }
        func cross(_ path: inout Path) {
            path.move(to: CGPoint(x: x - r, y: y - r)); path.addLine(to: CGPoint(x: x + r, y: y + r))
            path.move(to: CGPoint(x: x - r, y: y + r)); path.addLine(to: CGPoint(x: x + r, y: y - r))
        }
        func dot(_ path: inout Path) {
            let d = max(0.7, r * 0.3)
            path.addEllipse(in: CGRect(x: x - d, y: y - d, width: 2 * d, height: 2 * d))
        }
        switch type {
        case 2: plus(&outline)
        case 3: cross(&outline)
        case 4: plus(&outline); cross(&outline)
        case 5: dot(&fill)
        default:
            let shape: Path
            switch type {
            case 11...14: shape = Path(rect)
            case 15...18: shape = polygon([CGPoint(x: x, y: y - r), CGPoint(x: x + r, y: y), CGPoint(x: x, y: y + r), CGPoint(x: x - r, y: y)])
            case 19...21: shape = polygon([CGPoint(x: x, y: y - r), CGPoint(x: x + r, y: y + r), CGPoint(x: x - r, y: y + r)])
            case 22...24: shape = polygon([CGPoint(x: x + r, y: y), CGPoint(x: x - r, y: y + r), CGPoint(x: x - r, y: y - r)])
            case 25...27: shape = polygon([CGPoint(x: x - r, y: y), CGPoint(x: x + r, y: y - r), CGPoint(x: x + r, y: y + r)])
            case 28...30: shape = polygon([CGPoint(x: x, y: y + r), CGPoint(x: x - r, y: y - r), CGPoint(x: x + r, y: y - r)])
            default: shape = Path(ellipseIn: rect)
            }
            if [6, 12, 16, 20, 23, 26, 29].contains(type) { fill.addPath(shape) }
            else { outline.addPath(shape) }
            if [7, 13, 17, 21, 24, 27, 30].contains(type) { dot(&fill) }
            if [8, 18].contains(type) { plus(&outline) }
            if [9, 14].contains(type) { cross(&outline) }
            if type == 10 { outline.addEllipse(in: rect.insetBy(dx: r * 0.6, dy: r * 0.6)) }
        }
    }

}
