struct ContourMeshVertex {
    let x: Double
    let y: Double
    let z: Double

    func crossing(_ other: Self, at limit: Double) -> Self {
        let portion = (limit - z) / (other.z - z)
        return Self(x: x + (other.x - x) * portion, y: y + (other.y - y) * portion, z: limit)
    }

    static func clip(_ polygon: [Self], at limit: Double, keepingAbove: Bool) -> [Self] {
        guard var previous = polygon.last else { return [] }
        var result: [Self] = []
        func inside(_ point: Self) -> Bool { keepingAbove ? point.z >= limit : point.z <= limit }
        for point in polygon {
            if inside(previous) != inside(point) { result.append(previous.crossing(point, at: limit)) }
            if inside(point) { result.append(point) }
            previous = point
        }
        return result
    }
}
