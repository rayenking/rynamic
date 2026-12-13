import SwiftUI

/// The Santoryu logo: a bold "R" whose stem is three slashes, with a gold blade in its leg.
/// Drawn from the 863 × 646 source artwork, scaled to any frame (keep that aspect).
struct SantoryuLogo: View {
    /// Color of the "R" body: ink green on light islands, ivory on dark ones.
    var body_: Color
    var slashes: Color
    var blade = Color(hex: "#C49A4A")

    static let aspect: CGFloat = 863.0 / 646.0

    var body: some View {
        ZStack {
            SantoryuR().fill(body_)
            SantoryuBlade().fill(blade)
            SantoryuSlashes().fill(slashes)
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
    }
}

/// Maps points from the source artwork (x 165…1028, y 316…962) into a rect.
private struct Art {
    let r: CGRect
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: r.minX + (x - 165) / 863 * r.width, y: r.minY + (y - 316) / 646 * r.height)
    }
}

struct SantoryuR: Shape {
    func path(in rect: CGRect) -> Path {
        let a = Art(r: rect)
        var p = Path()
        p.move(to: a.p(285, 316))
        p.addLine(to: a.p(820, 316))
        p.addCurve(to: a.p(1028, 520), control1: a.p(950, 316), control2: a.p(1028, 410))
        p.addCurve(to: a.p(835, 720), control1: a.p(1028, 640), control2: a.p(950, 705))
        p.addLine(to: a.p(1015, 962))
        p.addLine(to: a.p(803, 962))
        p.addLine(to: a.p(637, 730))
        p.addLine(to: a.p(708, 608))
        p.addLine(to: a.p(790, 608))
        p.addCurve(to: a.p(870, 520), control1: a.p(842, 608), control2: a.p(870, 570))
        p.addCurve(to: a.p(805, 450), control1: a.p(870, 478), control2: a.p(842, 450))
        p.addLine(to: a.p(385, 450))
        p.closeSubpath()
        return p
    }
}

struct SantoryuBlade: Shape {
    func path(in rect: CGRect) -> Path {
        let a = Art(r: rect)
        var p = Path()
        p.move(to: a.p(762, 720))
        p.addCurve(to: a.p(965, 962), control1: a.p(840, 800), control2: a.p(910, 890))
        p.addLine(to: a.p(928, 962))
        p.addCurve(to: a.p(762, 720), control1: a.p(880, 880), control2: a.p(810, 780))
        p.closeSubpath()
        return p
    }
}

struct SantoryuSlashes: Shape {
    func path(in rect: CGRect) -> Path {
        let a = Art(r: rect)
        let w = 62 / 863 * rect.width
        var p = Path()
        for dx in [0, 120, 240] as [CGFloat] {
            var s = Path()
            s.move(to: a.p(198 + dx, 930))
            s.addLine(to: a.p(470 + dx, 500))
            p.addPath(s.strokedPath(StrokeStyle(lineWidth: w, lineCap: .round)))
        }
        return p
    }
}
