import SwiftUI
import SigmaCore

struct ResponseSurfacePlotForm: View {
    let model: LinearRegressionModel
    let source: AnalysisRun
    let worksheet: Worksheet?
    let addResult: (AnalysisRun) -> Void

    @State private var x = ""
    @State private var y = ""
    @State private var lower: [String: String] = [:]
    @State private var upper: [String: String] = [:]
    @State private var held: [String: String] = [:]
    @State private var categories: [String: Cell] = [:]
    @State private var error: String?

    private var continuous: [RegressionPredictor] { model.predictors.filter { !$0.isCategorical } }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            GridRow {
                Text("Ось").font(.caption)
                Text("Фактор").font(.caption)
                Text("От").font(.caption)
                Text("До").font(.caption)
            }
            axisRow("X", selected: $x, excluding: y)
            axisRow("Y", selected: $y, excluding: x)
            ForEach(model.predictors.filter { $0.id != x && $0.id != y }) { predictor in
                GridRow {
                    Text("Фикс.")
                    Text(predictor.name)
                    if let first = categories[predictor.id] ?? predictor.levels.first {
                        Picker(predictor.name, selection: Binding(get: { categories[predictor.id] ?? first },
                                                                 set: { categories[predictor.id] = $0 })) {
                            ForEach(predictor.levels, id: \.self) { Text($0.text).tag($0) }
                        }
                        .labelsHidden()
                        .gridCellColumns(2)
                    } else {
                        TextField(predictor.name, text: field($held, predictor.id))
                            .accessibilityLabel("Фиксированное значение · \(predictor.name)")
                            .gridCellColumns(2)
                    }
                }
            }
            Button("Построить графики", action: generate)
                .buttonStyle(.borderedProminent)
                .gridCellColumns(4)
            if let error {
                Text(error).font(.callout).foregroundStyle(.red).gridCellColumns(4)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
        .onAppear(perform: setDefaults)
    }

    private func axisRow(_ label: String, selected: Binding<String>, excluding: String) -> some View {
        GridRow {
            Text(label)
            Picker("Фактор оси \(label)", selection: selected) {
                ForEach(continuous.filter { $0.id != excluding }) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
            TextField("От", text: field($lower, selected.wrappedValue))
                .accessibilityLabel("Нижняя граница оси \(label)")
            TextField("До", text: field($upper, selected.wrappedValue))
                .accessibilityLabel("Верхняя граница оси \(label)")
        }
    }

    private func field(_ values: Binding<[String: String]>, _ key: String) -> Binding<String> {
        Binding(get: { values.wrappedValue[key] ?? "" }, set: { values.wrappedValue[key] = $0 })
    }

    private func setDefaults() {
        guard x.isEmpty, continuous.count >= 2 else { return }
        x = continuous[0].id
        y = continuous[1].id
        for predictor in model.predictors {
            if predictor.isCategorical {
                categories[predictor.id] = predictor.levels.min {
                    if let left = $0.number, let right = $1.number { return left < right }
                    return $0.text < $1.text
                }
                continue
            }
            let numbers = worksheet?.columns.first(where: { $0.id == predictor.id })?
                .values.compactMap(\.number).filter(\.isFinite) ?? []
            let low = numbers.min()
            let high = numbers.max()
            if let low, let high, low < high {
                lower[predictor.id] = String(low)
                upper[predictor.id] = String(high)
            }
            if !numbers.isEmpty {
                held[predictor.id] = String(numbers.reduce(0) { $0 + $1 / Double(numbers.count) })
            }
        }
    }

    private func generate() {
        do {
            func number(_ text: String?, label: String) throws -> Double {
                let entered = text?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                guard let entered, let value = Double(entered), value.isFinite else {
                    throw SigmaError.invalid("Укажите число для «\(label)».")
                }
                return value
            }

            func axis(_ id: String) throws -> ResponseSurfaceGrid.Axis {
                guard let predictor = continuous.first(where: { $0.id == id }) else {
                    throw SigmaError.invalid("Выберите непрерывный фактор.")
                }
                return try .init(id: id, name: predictor.name,
                                 lower: number(lower[id], label: "\(predictor.name), от"),
                                 upper: number(upper[id], label: "\(predictor.name), до"))
            }

            var fixed = categories
            for predictor in continuous where predictor.id != x && predictor.id != y {
                fixed[predictor.id] = try .number(number(held[predictor.id], label: predictor.name))
            }
            let grid = try ResponseSurfaceGrid.make(model: model, x: axis(x), y: axis(y), fixed: fixed)
            error = nil
            addResult(grid.report(for: source))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ResponseSurfacePlotView: View {
    private enum Mode: String, CaseIterable {
        case contour = "Контурный график"
        case surface = "3D-поверхность"
    }

    let grid: ResponseSurfaceGrid
    @State private var mode = Mode.contour
    @State private var azimuth = 35.0
    private static let colors: [Color] = [
        Color(red: 0.15, green: 0.20, blue: 0.37),
        Color(red: 0.19, green: 0.31, blue: 0.57),
        Color(red: 0.16, green: 0.46, blue: 0.63),
        Color(red: 0.15, green: 0.60, blue: 0.62),
        Color(red: 0.37, green: 0.71, blue: 0.53),
        Color(red: 0.69, green: 0.78, blue: 0.42),
        Color(red: 0.94, green: 0.77, blue: 0.36)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Вид графика", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
            if mode == .surface {
                Slider(value: $azimuth, in: -180...180) { Text("Поворот") }
                    .frame(maxWidth: 360)
            }
            Canvas { context, size in
                if mode == .contour { drawContour(context, size: size) }
                else { drawSurface(context, size: size) }
            }
            .frame(height: 360)
            .accessibilityLabel("\(mode.rawValue) · \(grid.response)")
            .accessibilityValue("\(grid.x.name), \(grid.y.name). Отклик от \(formatted(grid.bounds.lowerBound)) до \(formatted(grid.bounds.upperBound)).")
            legend
            if !grid.fixed.isEmpty {
                Text(grid.fixed.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .textSelection(.enabled)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 9) {
            Text(grid.response).font(.caption.bold())
            Text(formatted(grid.bounds.lowerBound))
            HStack(spacing: 0) {
                ForEach(Self.colors.indices, id: \.self) { Self.colors[$0] }
            }
            .frame(width: 112, height: 10)
            .clipShape(.rect(cornerRadius: 3))
            .accessibilityHidden(true)
            Text(formatted(grid.bounds.upperBound))
        }
        .font(.caption)
        .monospacedDigit()
    }

    private struct Point {
        let x: Double
        let y: Double
        let z: Double

        func crossing(_ other: Point, at limit: Double) -> Point {
            let portion = (limit - z) / (other.z - z)
            return Point(x: x + (other.x - x) * portion, y: y + (other.y - y) * portion, z: limit)
        }
    }

    private var mesh: [[Point?]] {
        let last = Double(grid.values.count - 1)
        let bounds = grid.bounds
        let span = bounds.upperBound - bounds.lowerBound
        return grid.values.enumerated().map { row, values in
            values.enumerated().map { col, value in
                value.map { Point(x: Double(col) / last, y: Double(row) / last,
                                  z: span > 0 ? ($0 - bounds.lowerBound) / span : 0.5) }
            }
        }
    }

    private func clip(_ polygon: [Point], at limit: Double, keepingAbove: Bool) -> [Point] {
        guard var previous = polygon.last else { return [] }
        var result: [Point] = []
        func inside(_ point: Point) -> Bool { keepingAbove ? point.z >= limit : point.z <= limit }
        for point in polygon {
            if inside(previous) != inside(point) { result.append(previous.crossing(point, at: limit)) }
            if inside(point) { result.append(point) }
            previous = point
        }
        return result
    }

    private func drawContour(_ context: GraphicsContext, size: CGSize) {
        let area = CGRect(x: 65, y: 15, width: max(1, size.width - 89), height: max(1, size.height - 73))
        let points = mesh
        let bands = Self.colors.count
        func screen(_ point: Point) -> CGPoint {
            CGPoint(x: area.minX + point.x * area.width, y: area.maxY - point.y * area.height)
        }

        var fills = Array(repeating: Path(), count: bands)
        for y in 0..<(points.count - 1) {
            for x in 0..<(points.count - 1) {
                let a = points[y][x], b = points[y][x+1], c = points[y+1][x], d = points[y+1][x+1]
                for corners in [[a, b, d], [a, d, c]] {
                    let triangle = corners.compactMap { $0 }
                    if triangle.count < 3 { continue }
                    for band in 0..<bands {
                        let low = Double(band) / Double(bands)
                        let high = Double(band + 1) / Double(bands)
                        let segment = clip(clip(triangle, at: low, keepingAbove: true), at: high, keepingAbove: false)
                        if let first = segment.first {
                            fills[band].move(to: screen(first))
                            for vertex in segment.dropFirst() { fills[band].addLine(to: screen(vertex)) }
                            fills[band].closeSubpath()
                        }
                    }
                }
            }
        }
        for band in 0..<bands { context.fill(fills[band], with: .color(Self.colors[band])) }
        context.stroke(Path(area), with: .color(.primary.opacity(0.4)), lineWidth: 1)
        for fraction in [0.0, 0.5, 1.0] {
            let x = area.minX + area.width * fraction
            let y = area.maxY - area.height * fraction
            context.draw(Text(formatted(grid.x.at(fraction))).font(.caption), at: CGPoint(x: x, y: area.maxY + 11))
            context.draw(Text(formatted(grid.y.at(fraction))).font(.caption),
                         at: CGPoint(x: area.minX - 7, y: y), anchor: .trailing)
        }
        context.draw(Text(grid.x.name).font(.callout), at: CGPoint(x: area.midX, y: area.maxY + 33))
        var yTitle = context
        yTitle.translateBy(x: 10, y: area.midY)
        yTitle.rotate(by: .degrees(-90))
        yTitle.draw(Text(grid.y.name).font(.callout), at: .zero)
    }

    private func drawSurface(_ context: GraphicsContext, size: CGSize) {
        let points = mesh
        let angle = azimuth * .pi / 180
        let scale = min(size.width * 0.64, size.height * 0.72)
        func screen(_ point: Point) -> CGPoint {
            let x = point.x - 0.5
            let y = point.y - 0.5
            let across = x * cos(angle) - y * sin(angle)
            let depth = x * sin(angle) + y * cos(angle)
            return CGPoint(x: size.width * 0.5 + scale * across,
                           y: size.height * 0.70 + scale * (depth * 0.44 - point.z * 0.54))
        }

        let origin = Point(x: 0, y: 0, z: 0)
        let endpoints = [
            (Point(x: 1, y: 0, z: 0), grid.x.name, grid.x.lower, grid.x.upper),
            (Point(x: 0, y: 1, z: 0), grid.y.name, grid.y.lower, grid.y.upper),
            (Point(x: 0, y: 0, z: 1), grid.response, grid.bounds.lowerBound, grid.bounds.upperBound)
        ]
        for (end, label, low, high) in endpoints {
            let finish = screen(end)
            context.stroke(Path { path in
                path.move(to: screen(origin))
                path.addLine(to: finish)
            }, with: .color(.primary.opacity(0.5)), lineWidth: 1)
            let vertical = end.z == 1
            let anchor: UnitPoint = vertical ? .bottom : .top
            let mid = screen(Point(x: end.x * 0.5, y: end.y * 0.5, z: end.z * 0.5))
            context.draw(Text(label).font(.caption.bold()),
                         at: CGPoint(x: mid.x, y: mid.y + (vertical ? -10 : 17)), anchor: anchor)
            context.draw(Text(formatted(high)).font(.caption), at: finish, anchor: anchor)
            if vertical {
                let start = screen(origin)
                context.draw(Text(formatted(low)).font(.caption),
                             at: CGPoint(x: start.x, y: start.y + 5), anchor: .top)
            }
        }
        func trace(_ line: [Point?]) {
            for (first, second) in zip(line, line.dropFirst()) {
                guard let first, let second else { continue }
                let band = min(Self.colors.count - 1, Int((first.z + second.z) * Double(Self.colors.count) / 2))
                context.stroke(Path { path in
                    path.move(to: screen(first))
                    path.addLine(to: screen(second))
                }, with: .color(Self.colors[band]), lineWidth: 1.25)
            }
        }
        for index in points.indices {
            trace(points[index])
            trace(points.map { $0[index] })
        }
    }

    private func formatted(_ number: Double) -> String {
        number.formatted(.number.precision(.significantDigits(1...5)))
    }
}
