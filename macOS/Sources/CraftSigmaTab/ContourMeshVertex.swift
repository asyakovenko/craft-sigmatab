struct ContourMeshVertex {
    let x: Double
    let y: Double
    let z: Double

    func crossing(_ other: Self, at limit: Double) -> Self {
        if limit == z { return self }
        if limit == other.z { return other }
        let span = other.z - z
        // Finite endpoints of opposite signs can overflow when subtracted.
        let portion = span.isFinite ? (limit - z) / span
            : (limit / 2 - z / 2) / (other.z / 2 - z / 2)
        func interpolate(_ start: Double, _ end: Double) -> Double {
            let delta = end - start
            return delta.isFinite ? start + delta * portion : (1 - portion) * start + portion * end
        }
        return Self(x: interpolate(x, other.x), y: interpolate(y, other.y), z: limit)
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
