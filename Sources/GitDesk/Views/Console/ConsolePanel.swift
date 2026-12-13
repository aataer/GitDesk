import SwiftUI

/// The Git console as a right-hand panel, resized by dragging its left edge.
///
/// Laid out by SwiftUI rather than with `.inspector`: the inspector's split view and the screens
/// next to it disagreed about widths, which pushed the screens and the console past the window's edges.
struct ConsolePanel: View {
    let console: ConsoleModel
    /// The width the user chose.
    @Binding var width: Double
    /// What's left next to the screen; the panel narrows (down to its minimum) to fit.
    let maxWidth: Double

    static let widthRange: ClosedRange<Double> = 260...560

    private var range: ClosedRange<Double> {
        Self.widthRange.lowerBound...max(Self.widthRange.lowerBound, min(Self.widthRange.upperBound, maxWidth))
    }

    var body: some View {
        HStack(spacing: 0) {
            ResizeHandle(axis: .horizontal, size: $width, range: range, growsTowardEnd: false)
            ConsoleView(console: console)
                .frame(width: min(max(width, range.lowerBound), range.upperBound))
        }
        .frame(maxHeight: .infinity)
    }
}
