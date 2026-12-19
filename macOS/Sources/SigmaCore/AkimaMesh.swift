import Foundation

// The Minitab 22.6 APOLYNOMIAL path uses nonic C² Hermite interpolation on a triangulation.
// Inside a triangle, the constraints follow Preusser (doi:10.1145/79505.79509).
enum AkimaMesh {
    typealias Point = SIMD2<Double>
    private typealias Triangle = [Int]

    private struct Edge: Hashable, Comparable {
        let a: Int, b: Int
        init(_ a: Int, _ b: Int) { self.a = min(a, b); self.b = max(a, b) }
        static func < (lhs: Self, rhs: Self) -> Bool { (lhs.a, lhs.b) < (rhs.a, rhs.b) }
    }

    private static let powers = (0...9).flatMap { i in (0...(9 - i)).map { (i, $0) } }
    private static let orders = (0...4).flatMap { n in (0...n).reversed().map { ($0, n - $0) } }
    private static let binomials: [[Double]] = {
        var rows: [[Double]] = [[1], [1, 1]]
        for n in 2...9 {
            let previous = rows[n - 1]
            var row = Array(repeating: 1.0, count: n + 1)
            for i in 1..<n { row[i] = previous[i - 1] + previous[i] }
            rows.append(row)
        }
        return rows
    }()
    private static let factorials: [Double] = [1, 1, 2, 6, 24, 120, 720, 5040, 40320, 362880]
    private static let vertices = [Point(1, 0), Point(0, 1), Point.zero]

    static func interpolate(points: [Point], z: [Double], xs: [Double], ys: [Double], outside: Double,
                            cancellation: () throws -> Void) throws -> [[Double]] {
        guard points.count >= 3, points.count == z.count,
              FittedGraphMesh.validAxis(xs), FittedGraphMesh.validAxis(ys),
              ys.count <= WorkbookReading.maxCells / xs.count,
              outside.isFinite, outside != WorkbookReading.minitabMissingNumber,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              z.allSatisfy({ $0.isFinite && $0 != WorkbookReading.minitabMissingNumber }) else {
            throw Statistics.rangeError
        }
        let origin = Point(xs[0], ys[0])
        let scale = max(xs.last! - origin.x, ys.last! - origin.y)
        guard scale > 0, scale.isFinite else { throw Statistics.rangeError }
        // Use a common scale so that angles and distances keep the original aspect ratio.
        let scaled = points.map { ($0 - origin) / scale }
        let triangles = try triangulate(scaled, cancellation: cancellation)
        guard !triangles.isEmpty else { throw SigmaError.invalid("Для метода Акимы точки X и Y не должны лежать на одной прямой.") }
        let jets = try derivatives(at: scaled, values: z, triangles: triangles, cancellation: cancellation)
        var result = Array(repeating: Array(repeating: outside, count: xs.count), count: ys.count)
        let gridX = xs.map { ($0 - origin.x) / scale }, gridY = ys.map { ($0 - origin.y) / scale }
        for indices in triangles {
            try cancellation()
            let points = indices.map { scaled[$0] }
            let horizontal = points.map(\.x), vertical = points.map(\.y)
            let xRange = horizontal.min()!...horizontal.max()!, yRange = vertical.min()!...vertical.max()!
            let columns = gridX.indices.filter { xRange.contains(gridX[$0]) }
            let rows = gridY.indices.filter { yRange.contains(gridY[$0]) }
            guard !columns.isEmpty, !rows.isEmpty else { continue }
            let u = points[0] - points[2], v = points[1] - points[2]
            let area = cross(u, v)
            let du = Point(v.y, -v.x) / area, dv = Point(-u.y, u.x) / area
            let polynomial = try patch(points: points, jets: indices.map { jets[$0] }, du: du, dv: dv)
            for row in rows {
                for column in columns {
                    let offset = Point(gridX[column], gridY[row]) - points[2]
                    let a = dot(du, offset), b = dot(dv, offset)
                    let tolerance = 16 * Double.ulpOfOne
                    guard a >= -tolerance, b >= -tolerance, a + b <= 1 + tolerance else { continue }
                    let value = polynomial.reversed().reduce(0.0) { sum, coefficients in
                        sum * a + coefficients.reversed().reduce(0.0) { $0 * b + $1 }
                    }
                    guard value.isFinite, value != WorkbookReading.minitabMissingNumber else { throw Statistics.rangeError }
                    result[row][column] = value
                }
            }
        }
        return result
    }

    private static func cross(_ a: Point, _ b: Point) -> Double { a.x * b.y - a.y * b.x }
    private static func dot(_ a: Point, _ b: Point) -> Double { a.x * b.x + a.y * b.y }

    private static func triangulate(_ points: [Point], cancellation: () throws -> Void) throws -> [Triangle] {
        let axis = points.last! - points[0]
        guard points.contains(where: { cross(axis, $0 - points[0]) != 0 }) else { return [] }
        func halfHullSize(_ ordered: [Point]) -> Int {
            var hull: [Point] = []
            for point in ordered {
                while hull.count >= 2 {
                    let last = hull[hull.count - 1], previous = hull[hull.count - 2]
                    if cross(last - previous, point - last) >= 0 { break }
                    hull.removeLast()
                }
                hull.append(point)
            }
            return hull.count - 1
        }
        let hullSize = halfHullSize(points) + halfHullSize(Array(points.reversed()))
        let expected = 2 * points.count - 2 - hullSize
        // A finite enclosing triangle can suppress faces on a shallow hull edge.
        // Expand it until all real faces remain after discarding the added vertices.
        for exponent in stride(from: 5, through: 45, by: 5) {
            let radius = Double(1 << exponent)
            let triangles = try triangulate(points, radius: radius, cancellation: cancellation)
            if triangles.count == expected { return triangles }
        }
        throw Statistics.rangeError
    }

    private static func triangulate(_ points: [Point], radius: Double, cancellation: () throws -> Void) throws -> [Triangle] {
        let n = points.count
        let sites = points + [Point(-radius, -radius), Point(radius, -radius), Point(0, radius)]
        var triangles = [[n, n + 1, n + 2]]
        for (index, point) in points.enumerated() {
            try cancellation()
            var boundary: [Edge: Int] = [:]
            triangles.removeAll { triangle in
                let a = sites[triangle[0]] - point, b = sites[triangle[1]] - point, c = sites[triangle[2]] - point
                let determinant = dot(a, a) * cross(b, c) + dot(b, b) * cross(c, a) + dot(c, c) * cross(a, b)
                guard determinant > 0 else { return false }
                for i in 0..<3 { boundary[Edge(triangle[i], triangle[(i + 1) % 3]), default: 0] += 1 }
                return true
            }
            for edge in boundary.keys.sorted() where boundary[edge] == 1 {
                let side = cross(sites[edge.b] - sites[edge.a], point - sites[edge.a])
                if side > 0 { triangles.append([edge.a, edge.b, index]) }
                if side < 0 { triangles.append([edge.b, edge.a, index]) }
            }
        }
        return triangles.filter { $0.allSatisfy { $0 < n } }
    }

    private static func derivatives(at points: [Point], values: [Double], triangles: [Triangle],
                                    cancellation: () throws -> Void) throws -> [[Double]] {
        var links = Array(repeating: Set<Int>(), count: points.count)
        for triangle in triangles {
            for i in 0..<3 {
                links[triangle[i]].insert(triangle[(i + 1) % 3])
                links[triangle[i]].insert(triangle[(i + 2) % 3])
            }
        }
        let neighbors = links.map { $0.sorted() }
        func gradient(_ z: [Double]) throws -> (x: [Double], y: [Double]) {
            var x = Array(repeating: 0.0, count: points.count), y = x
            for _ in 0..<15 {
                try cancellation()
                for i in points.indices {
                    var xx = 0.0, xy = 0.0, yy = 0.0, bx = 0.0, by = 0.0
                    for j in neighbors[i] {
                        let edge = points[j] - points[i]
                        let square = dot(edge, edge), divisor = sqrt(square) * square
                        xx += edge.x * edge.x / divisor
                        xy += edge.x * edge.y / divisor
                        yy += edge.y * edge.y / divisor
                        let projected = (x[j] / 2 + x[i]) * edge.x + (y[j] / 2 + y[i]) * edge.y
                        let residual = (1.5 * (z[j] - z[i]) - projected) / divisor
                        bx += residual * edge.x
                        by += residual * edge.y
                    }
                    let determinant = xx * yy - xy * xy
                    guard determinant > 0 else { throw Statistics.rangeError }
                    let dv = (by * xx - bx * xy) / determinant
                    x[i] += (bx - dv * xy) / xx
                    y[i] += dv
                }
            }
            guard x.allSatisfy(\.isFinite), y.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            return (x, y)
        }
        let first = try gradient(values)
        let dx = try gradient(first.x), dy = try gradient(first.y)
        let dxx = try gradient(dx.x), dyy = try gradient(dy.y)
        let dxxy = try gradient(dxx.y), dxyy = try gradient(dyy.x)
        let dxxx = try gradient(dxx.x), dyyy = try gradient(dyy.y)
        return points.indices.map { i in
            [values[i], first.x[i], first.y[i], dx.x[i], (dx.y[i] + dy.x[i]) / 2, dy.y[i],
             dxx.x[i], dxx.y[i], dyy.x[i], dyy.y[i], dxxx.x[i], dxxx.y[i],
             (dxxy.y[i] + dxyy.x[i]) / 2, dyyy.x[i], dyyy.y[i]]
        }
    }

    private static func power(_ x: Double, _ n: Int) -> Double { (0..<n).reduce(1.0) { value, _ in value * x } }

    private static func partialTerm(_ i: Int, _ j: Int, _ a: Int, _ b: Int, at p: Point) -> Double {
        guard i >= a, j >= b else { return 0 }
        return factorials[i] / factorials[i - a] * (factorials[j] / factorials[j - b])
            * power(p.x, i - a) * power(p.y, j - b)
    }

    private static func projected(_ a: Int, _ b: Int, _ jet: [Double], _ u: Point, _ v: Point) -> Double {
        var weights = [1.0]
        for direction in Array(repeating: u, count: a) + Array(repeating: v, count: b) {
            var next = Array(repeating: 0.0, count: weights.count + 1)
            for i in weights.indices {
                next[i] += weights[i] * direction.x
                next[i + 1] += weights[i] * direction.y
            }
            weights = next
        }
        let offset = (a + b) * (a + b + 1) / 2
        return weights.indices.reduce(0) { $0 + weights[$1] * jet[offset + $1] }
    }

    private static func edgeTerm(_ i: Int, _ j: Int, order: Int, degree: Int,
                                 start: Point, end: Point, normal: Point) -> Double {
        var result = 0.0
        for a in 0...order {
            let b = order - a, s = i - a, t = j - b
            guard s >= 0, t >= 0, s + t >= degree else { continue }
            let factor = binomials[order][a] * (factorials[i] / factorials[s]) * (factorials[j] / factorials[t])
                * power(normal.x, a) * power(normal.y, b)
            for m in max(0, degree - t)...min(s, degree) {
                let n = degree - m
                let x = binomials[s][m] * power(start.x, s - m) * power(end.x - start.x, m)
                let y = binomials[t][n] * power(start.y, t - n) * power(end.y - start.y, n)
                result += factor * x * y
            }
        }
        return result
    }

    private static func patch(points: [Point], jets: [[Double]], du: Point, dv: Point) throws -> [[Double]] {
        let u = points[0] - points[2], v = points[1] - points[2]
        var system = MixedMatrix(rows: powers.count, columns: powers.count)
        var rhs: [Double] = []
        for k in vertices.indices {
            for (a, b) in orders {
                for (column, exponents) in powers.enumerated() {
                    system[rhs.count, column] = partialTerm(exponents.0, exponents.1, a, b, at: vertices[k])
                }
                rhs.append(projected(a, b, jets[k], u, v))
            }
        }
        // Enforce shared edge normal derivatives of degree seven and five, respectively.
        for k in vertices.indices {
            let next = (k + 1) % 3
            let edge = points[next] - points[k]
            let physicalNormal = Point(-edge.y, edge.x)
            let normal = Point(dot(du, physicalNormal), dot(dv, physicalNormal))
            let unit = normal / max(abs(normal.x), abs(normal.y))
            for (order, degree) in [(1, 8), (2, 6), (2, 7)] {
                for (column, exponents) in powers.enumerated() {
                    system[rhs.count, column] = edgeTerm(exponents.0, exponents.1, order: order, degree: degree,
                                                        start: vertices[k], end: vertices[next], normal: unit)
                }
                rhs.append(0)
            }
        }
        // Solve with the u⁴v⁵ coefficient fixed to zero, then restore the interior degree of freedom.
        let interiorColumn = powers.firstIndex { $0 == (4, 5) }!
        system[rhs.count, interiorColumn] = 1
        rhs.append(0)
        guard let solution = system.solve(rhs) else { throw Statistics.rangeError }
        var poly = (0...9).map { Array(repeating: 0.0, count: 10 - $0) }
        for (column, pair) in powers.enumerated() { poly[pair.0][pair.1] = solution[column] }
        let center = interiorCoefficient(poly, points: points, jets: jets, u: u, v: v) / -3
        guard center.isFinite else { throw Statistics.rangeError }
        // u³v³(1-u-v)³ keeps the vertex values and all edge constraints fixed.
        for a in 0...3 {
            for b in 0...(3 - a) {
                let sign: Double = (a + b).isMultiple(of: 2) ? 1 : -1
                poly[3 + a][3 + b] += center * binomials[3][a] * binomials[3 - a][b] * sign
            }
        }
        return poly
    }

    // Interior condition from Preusser's nonic element (ACM Algorithm 684).
    private static func interiorCoefficient(_ q: [[Double]], points: [Point], jets: [[Double]],
                                            u: Point, v: Point) -> Double {
        let edge = points[1] - points[0]
        let alongV = dot(v, edge), alongU = -dot(u, edge)
        let scale = (abs(alongV) + abs(alongU)) / 2
        let b = alongV / scale, d = alongU / scale
        let bb = b * b, bd = b * d, dd = d * d
        let c1 = 32 * dd - 15 * bd + 25 * bb
        let c2 = 10 * dd + 15 * bd + 17 * bb
        let c3 = 12 * dd - 3 * bd + 5 * bb
        let c4 = 2 * dd + 3 * bd + 9 * bb
        let c5 = 25 * dd - 9 * bd + 18 * bb
        let c6 = 6 * dd + 15 * bd + 13 * bb
        let c7 = 18 * dd - 3 * bd + 11 * bb
        let c8 = 2 * dd + 15 * bd + 9 * bb
        let c9 = 18 * dd + 9 * bd + 11 * bb
        let c10 = 8 * dd + 15 * bd + 15 * bb
        var lowOrder = q[0][3] * c1 + q[3][0] * c2
        lowOrder += (q[0][4] + q[1][4]) * c3 + (q[4][0] + q[4][1]) * c4
        lowOrder += q[1][3] * c5 + q[3][1] * c6 + q[2][3] * c7 + q[3][2] * c8
        lowOrder += q[2][4] * c9 + q[4][2] * c10
        var vertex = projected(1, 3, jets[0], u, v) * (3.5 * (bb + dd) - 3 * bd)
        vertex += projected(3, 1, jets[1], u, v) * 2 * (bb + dd)
        vertex += projected(4, 0, jets[1], u, v) * (-0.25 * dd - 0.375 * bd - 1.125 * bb)
        vertex += projected(0, 4, jets[0], u, v) * (-1.5 * dd + 0.375 * bd - 0.625 * bb)
        vertex -= (projected(3, 0, jets[1], u, v) * c2 + projected(0, 3, jets[0], u, v) * c1) / 2
        var vv = 14 * q[7][2] + 27 * q[6][2] + 30 * q[5][2] - q[8][1] / 3
        vv += -84 * q[2][7] - 15 * q[2][6] + 30 * q[2][5]
        vv += (226 + 2.0 / 3) * q[1][8] + 63 * q[1][7] - 399 * q[0][9] - 84 * q[0][8]
        var uv = 151 * q[7][2] + 96 * q[6][2] + 60 * q[5][2]
        uv -= (81 + 2.0 / 3) * q[8][1] + 21 * q[7][1] + 3 * q[9][0]
        uv += 129 * q[2][7] + 96 * q[2][6] + 60 * q[2][5]
        uv -= (53 + 2.0 / 3) * q[1][8] + 21 * q[1][7] + 39 * q[0][9]
        var uu = -91 * q[7][2] - 15 * q[6][2] + 30 * q[5][2]
        uu += (230 + 2.0 / 3) * q[8][1] + 63 * q[7][1] - 399 * q[9][0] - 84 * q[8][0]
        uu += 21 * q[2][7] + 27 * q[2][6] + 30 * q[2][5] - (4 + 1.0 / 3) * q[1][8]
        return -(3 * lowOrder + vertex + vv * dd + uv * bd + uu * bb) / ((b + d) * (b + d))
    }
}
