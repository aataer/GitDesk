import GitCore
import SwiftUI

/// Draws one row of the commit graph: lane lines plus the commit dot.
struct CommitGraphCell: View {
    let row: GraphRow
    /// Lanes to reserve (the widest row loaded), so commit subjects line up.
    let laneCount: Int
    let isHead: Bool

    // Immutable Sendable constants, read from the Canvas renderer (which is not on the main actor).
    nonisolated static let laneWidth = 14.0
    /// Table cells are inset from the row edges; the canvas extends past them so lines connect.
    nonisolated private static let overhang = 6.0

    nonisolated static let palette: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .yellow, .red, .indigo, .mint, .brown, .cyan]

    var body: some View {
        Canvas { context, size in
            let top = 0.0
            let center = size.height / 2
            let bottom = size.height
            func x(_ lane: Int) -> Double { Self.laneWidth * (Double(lane) + 0.5) }
            func y(_ anchor: GraphLine.Anchor) -> Double {
                switch anchor {
                case .top: top
                case .center: center
                case .bottom: bottom
                }
            }

            for line in row.lines {
                var path = Path()
                let start = CGPoint(x: x(line.fromLane), y: y(line.fromAnchor))
                let end = CGPoint(x: x(line.toLane), y: y(line.toAnchor))
                path.move(to: start)
                if line.fromLane == line.toLane {
                    path.addLine(to: end)
                } else {
                    let midY = (start.y + end.y) / 2
                    path.addCurve(to: end, control1: CGPoint(x: start.x, y: midY), control2: CGPoint(x: end.x, y: midY))
                }
                context.stroke(path, with: .color(Self.color(line.colorIndex)), lineWidth: 2)
            }

            let dotCenter = CGPoint(x: x(row.lane), y: center)
            let radius = row.isMerge ? 3.5 : 4.5
            let dot = Path(ellipseIn: CGRect(x: dotCenter.x - radius, y: dotCenter.y - radius,
                                             width: radius * 2, height: radius * 2))
            context.fill(dot, with: .color(Self.color(row.colorIndex)))
            if isHead {
                let ring = Path(ellipseIn: CGRect(x: dotCenter.x - 7, y: dotCenter.y - 7, width: 14, height: 14))
                context.stroke(ring, with: .color(Self.color(row.colorIndex)), lineWidth: 1.5)
            }
        }
        .frame(width: Self.laneWidth * Double(max(laneCount, row.laneCount)))
        .padding(.vertical, -Self.overhang)
        .accessibilityHidden(true)
    }

    nonisolated static func color(_ index: Int) -> Color {
        palette[index % palette.count]
    }
}
