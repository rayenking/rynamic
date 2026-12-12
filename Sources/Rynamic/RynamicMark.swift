import SwiftUI

/// Rynamic logo: an R with a pill-shaped hole. Coordinates from assets/icon.svg.
struct RynamicMark: Shape {
    func path(in rect: CGRect) -> Path {
        let box = CGRect(x: 305, y: 306, width: 415, height: 411)
        var stem = Path(); stem.addRoundedRect(in: CGRect(x: 305, y: 306, width: 110, height: 411),
                                               cornerSize: CGSize(width: 22, height: 22))
        var bowl = Path()
        bowl.move(to: CGPoint(x: 327, y: 306))
        bowl.addLine(to: CGPoint(x: 588, y: 306))
        bowl.addArc(center: CGPoint(x: 588, y: 425.5), radius: 119.5,
                    startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        bowl.addLine(to: CGPoint(x: 327, y: 545))
        bowl.closeSubpath()
        var leg = Path()
        leg.move(to: CGPoint(x: 455, y: 500))
        leg.addLine(to: CGPoint(x: 600, y: 500))
        leg.addLine(to: CGPoint(x: 708, y: 666))
        leg.addQuadCurve(to: CGPoint(x: 708, y: 703), control: CGPoint(x: 720, y: 686))
        leg.addQuadCurve(to: CGPoint(x: 680, y: 717), control: CGPoint(x: 698, y: 717))
        leg.addLine(to: CGPoint(x: 626, y: 717))
        leg.addQuadCurve(to: CGPoint(x: 600, y: 705), control: CGPoint(x: 610, y: 717))
        leg.addLine(to: CGPoint(x: 461, y: 545))
        leg.closeSubpath()
        var counter = Path()
        counter.addRoundedRect(in: CGRect(x: 377, y: 376, width: 252, height: 100), cornerSize: CGSize(width: 50, height: 50))

        let r = stem.union(bowl).union(leg).subtracting(counter)
        let s = min(rect.width / box.width, rect.height / box.height)
        let t = CGAffineTransform(translationX: rect.midX - box.midX * s, y: rect.midY - box.midY * s).scaledBy(x: s, y: s)
        return r.applying(t)
    }
}
