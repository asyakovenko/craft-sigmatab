import SwiftUI
import SigmaCore

struct OverlaidContourView: View {
    let plot: OverlaidContour
    private let colors: [Color] = [.blue,.red,.green,.purple,.orange,.brown,.cyan,.pink]
    @State private var marker: CGPoint?

    var body: some View {
        VStack {
            Text(plot.title).font(.headline)
            HStack(alignment:.top) {
                Canvas { context,size in draw(context,size:size) }
                    .frame(minWidth:280,minHeight:280)
                    .gesture(SpatialTapGesture().onEnded { marker = $0.location })
                    .accessibilityLabel(plot.title)
                ViewThatFits(in: .vertical) {
                    legend.fixedSize(horizontal: false, vertical: true)
                    ScrollView { legend }
                }.frame(width: 155, height: 280, alignment: .topLeading).font(.caption)
            }
        }.padding(8)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(plot.layers.indices, id: \.self) { i in
                let layer = plot.layers[i]
                Text(layer.response).bold()
                ForEach([false, true], id: \.self) { high in
                    HStack {
                        Path { path in
                            path.move(to: .init(x: 0, y: 4))
                            path.addLine(to: .init(x: 26, y: 4))
                        }
                        .stroke(colors[i % colors.count], style: .init(lineWidth: 1.5, dash: high ? [4, 3] : []))
                        .frame(width: 28, height: 8)
                        Text((high ? layer.limits.upperBound : layer.limits.lowerBound).formatted())
                    }
                }
            }
            if !plot.fixed.isEmpty { Text("Фиксированные значения").bold() }
            ForEach(plot.fixed, id: \.self) { Text($0) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func draw(_ ctx: GraphicsContext,size: CGSize) {
        let labelWidth = plot.layers[0].mesh.ys.map { y in
            ctx.resolve(Text(y.formatted(.number.precision(.fractionLength(0...2)))).font(.caption2)).measure(in:size).width
        }.max() ?? 0
        let margin = max(48,labelWidth+28)
        let rect = CGRect(x:margin,y:14,width:max(1,size.width-margin-17),height:max(1,size.height-62))
        let mesh = plot.layers[0].mesh, xs = mesh.xs, ys = mesh.ys
        func point(_ p: ContourMeshVertex) -> CGPoint {
            CGPoint(x:rect.minX+(p.x-xs[0])/(xs.last!-xs[0])*rect.width,
                    y:rect.maxY-(p.y-ys[0])/(ys.last!-ys[0])*rect.height)
        }
        ctx.fill(Path(rect),with:.color(.white))
        var contours = [(Path,Color,Bool)]()
        for (i,layer) in plot.layers.enumerated() {
            var outside = Path(), lines = [Path(),Path()]
            func triangle(_ vertices: [ContourMeshVertex]) {
                for (j,bound) in [layer.limits.lowerBound,layer.limits.upperBound].enumerated() {
                    if vertices.contains(where:{ j == 0 ? $0.z < bound : $0.z > bound }) {
                        let polygon = ContourMeshVertex.clip(vertices,at:bound,keepingAbove:j == 1)
                        if polygon.count >= 3 {
                            outside.move(to:point(polygon[0]))
                            for v in polygon.dropFirst() { outside.addLine(to:point(v)) }
                            outside.closeSubpath()
                        }
                    }
                    let hits = vertices.indices.compactMap { k -> CGPoint? in
                        let a = vertices[k], b = vertices[(k+1)%3]
                        return (a.z < bound) != (b.z < bound) ? point(a.crossing(b,at:bound)) : nil
                    }
                    if hits.count == 2 { lines[j].move(to:hits[0]); lines[j].addLine(to:hits[1]) }
                }
            }
            for row in 0..<ys.count-1 {
                for col in 0..<xs.count-1 {
                    func vertex(_ r:Int,_ c:Int) -> ContourMeshVertex {
                        .init(x:xs[c],y:ys[r],z:layer.valueForContour(layer.mesh.values[r][c]))
                    }
                    let a = vertex(row,col), b = vertex(row,col+1), c = vertex(row+1,col), d = vertex(row+1,col+1)
                    triangle([a,b,d]); triangle([a,d,c])
                }
            }
            ctx.fill(outside,with:.color(Color(white:0.8)),style:FillStyle(antialiased:false))
            for j in lines.indices { contours.append((lines[j],colors[i%colors.count],j == 1)) }
        }
        for (line,color,high) in contours { ctx.stroke(line,with:.color(color),style:.init(lineWidth:1.5,dash:high ? [4,3] : [])) }
        ctx.stroke(Path(rect),with:.color(.gray),lineWidth:0.6)
        func label(_ n:Double) -> Text { Text(n.formatted(.number.precision(.fractionLength(0...2)))).font(.caption2) }
        for i in 0...4 {
            let t = Double(i)/4
            ctx.draw(label(xs[0]*(1-t)+xs.last!*t),at:.init(x:rect.minX+t*rect.width,y:rect.maxY+11))
            ctx.draw(label(ys[0]*(1-t)+ys.last!*t),at:.init(x:rect.minX-5,y:rect.maxY-t*rect.height),anchor:.trailing)
        }
        ctx.draw(Text(plot.x).font(.caption),at:.init(x:rect.midX,y:rect.maxY+31))
        var rotated = ctx
        rotated.translateBy(x:9,y:rect.midY); rotated.rotate(by:.degrees(-90))
        rotated.draw(Text(plot.y).font(.caption),at:.zero)
        if let marker, rect.contains(marker) {
            let x = xs[0]+(marker.x-rect.minX)/rect.width*(xs.last!-xs[0])
            let y = ys[0]+(rect.maxY-marker.y)/rect.height*(ys.last!-ys[0])
            let values = plot.layers.compactMap { layer in layer.mesh.value(x:x,y:y).map { layer.response + " " + $0.formatted(.number.precision(.fractionLength(0...2))) } }
            ctx.fill(Path(ellipseIn:CGRect(x:marker.x-3,y:marker.y-3,width:6,height:6)),with:.color(.black))
            ctx.draw(Text(values.joined(separator:" · ")).font(.caption),at:.init(x:rect.midX,y:rect.minY-6))
        }
    }
}
