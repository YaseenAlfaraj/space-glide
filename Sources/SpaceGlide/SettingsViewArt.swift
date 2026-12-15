import SwiftUI

// Shared by the window illustration and the moving marker in the curve editor.
@MainActor
enum Glider {
    static let image = NSImage(size: NSSize(width: 100, height: 60), flipped: true) { _ in
        let coral = NSColor(srgbRed: 1, green: 0.34, blue: 0.24, alpha: 1)
        let ink = NSColor(srgbRed: 0.08, green: 0.10, blue: 0.23, alpha: 1)
        let gold = NSColor(srgbRed: 1, green: 0.77, blue: 0.23, alpha: 1)
        func polygon(_ points: [CGPoint], _ color: NSColor) {
            let path = NSBezierPath()
            path.move(to: points[0])
            for point in points.dropFirst() { path.line(to: point) }
            path.close()
            color.setFill()
            path.fill()
        }
        func oval(_ rect: CGRect, _ color: NSColor) {
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
        polygon([.init(x: 0,y: 30), .init(x: 32,y: 21), .init(x: 32,y: 39)], gold)
        polygon([.init(x: 14,y: 30), .init(x: 31,y: 26), .init(x: 31,y: 34)], .white)
        for y in [2,58] {
            polygon([.init(x: 23,y: y), .init(x: 47,y: y == 2 ? 5 : 55),
                     .init(x: 68,y: 30), .init(x: 39,y: 30)], coral)
        }
        oval(CGRect(x: 28,y: 11,width: 70,height: 38), .white)
        oval(CGRect(x: 53,y: 16,width: 39,height: 27), ink)
        for x in [66,80] {
            oval(CGRect(x: x,y: 24,width: 4,height: 10), .cyan)
        }
        polygon([.init(x: 16,y: 30), .init(x: 46,y: 26), .init(x: 53,y: 30),
                 .init(x: 46,y: 34)], coral)
        return true
    }
}

struct FlightBanner: View {
    let title: String
    let detail: String

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.21),
                                    Color(red: 0.19, green: 0.21, blue: 0.48)],
                           startPoint: .leading, endPoint: .trailing)
            Canvas { context, size in
                let w = size.width
                for i in 1...49 {
                    let x = CGFloat((i * 113) % Int(w))
                    let y = CGFloat((i * i * 7 + i * 29) % 101)
                    guard x > 322 || y < 12 || y > 88 else { continue }
                    let r: CGFloat = i.isMultiple(of: 4) ? 1.2 : 0.7
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r*2, height: r*2)),
                                 with: .color(.white.opacity(0.65)))
                }
                for (x,y) in [(w-288, 32.0), (w-184, 76), (w-111, 19), (w-23, 46)] {
                    var star = Path()
                    star.move(to: CGPoint(x: x, y: y-6))
                    for (dx,dy) in [(1.3,-1.3),(5,0),(1.3,1.3),(0,6),(-1.3,1.3),(-5,0),(-1.3,-1.3)] {
                        star.addLine(to: CGPoint(x: x+dx, y: y+dy))
                    }
                    context.fill(star, with: .color(.white))
                }
                // Three parallel contrails sweep up from below the window edge.
                for (index, color) in [Color.cyan, .white, .orange].enumerated() {
                    let offset = CGFloat(index) * 6
                    var trail = Path()
                    trail.move(to: CGPoint(x: w-343, y: 131+offset))
                    trail.addQuadCurve(to: CGPoint(x: w-167, y: 54+offset),
                                       control: CGPoint(x: w-277, y: 80+offset))
                    context.stroke(trail, with: .color(color), lineWidth: 4)
                }
                context.translateBy(x: w-46, y: 88)
                context.rotate(by: .degrees(-19))
                let planet = Path(ellipseIn: CGRect(x: -45, y: -45, width: 90, height: 90))
                context.fill(planet, with: .linearGradient(Gradient(colors: [.yellow, .orange, .pink]),
                             startPoint: CGPoint(x: 0,y: -45), endPoint: CGPoint(x: 0,y: 41)))
                var ring = Path()
                ring.addArc(center: .zero, radius: 76, startAngle: .degrees(-55),
                            endAngle: .degrees(235), clockwise: false)
                context.scaleBy(x: 1, y: 0.24)
                context.stroke(ring, with: .color(.white.opacity(0.85)), lineWidth: 12)
            }
            Image(nsImage: Glider.image)
                .rotationEffect(.degrees(-19))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 89)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 30, weight: .heavy, design: .rounded))
                Text(detail).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.84))
            }
            .foregroundStyle(.white)
            .padding(.leading, 24)
        }
        .frame(height: 100)
        .clipped()
        .accessibilityElement(children: .combine)
    }
}
