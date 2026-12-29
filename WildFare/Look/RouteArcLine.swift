import SwiftUI

/// A route off the map: the same bowed arc the maps draw, laid flat across a row. Dots at the
/// ends, a ring for each stop, and, when asked for, a plane at the top of the arc.
struct RouteArcLine: View {
    var stops = 0
    var ends = true
    var plane = false
    var color: Color = Theme.ink.opacity(0.45)
    var lineWidth: CGFloat = 1
    var planeColor: Color = Theme.ember

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 3
            let base = geometry.size.height - inset
            // The peak is half the bow, so this puts the top of the arc near the top of the row.
            let arc = RouteArc(
                from: CGPoint(x: inset, y: base),
                to: CGPoint(x: geometry.size.width - inset, y: base),
                maxBow: 2 * (geometry.size.height - 2 * inset)
            )
            ZStack {
                arc.stroke(color, lineWidth: lineWidth)
                if ends {
                    endDot.position(arc.from)
                    endDot.position(arc.to)
                }
                // More than three stops would crowd the line; three rings say "several".
                let rings = min(max(stops, 0), 3)
                ForEach(0..<rings, id: \.self) { index in
                    Circle()
                        .strokeBorder(Theme.ember, lineWidth: 1.5)
                        .background(Circle().fill(Theme.sheet))
                        .frame(width: 8, height: 8)
                        .position(arc.position(at: CGFloat(index + 1) / CGFloat(rings + 1)).point)
                }
                if plane {
                    Image(systemName: "airplane")
                        .font(.footnote)
                        .foregroundStyle(planeColor)
                        .position(arc.position(at: 0.5).point)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var endDot: some View {
        Circle()
            .fill(Theme.ink)
            .frame(width: 6, height: 6)
    }
}
