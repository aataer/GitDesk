import SwiftUI

/// Two panes with a draggable divider, laid out by SwiftUI.
///
/// Used instead of `HSplitView`/`VSplitView`: those AppKit split views extend under the sidebar on
/// macOS 26 and get their width wrong when something (the Git console) sits to their right, and
/// they fought the window's other split views, pushing content off the window's edges.
struct ResizableSplit<First: View, Second: View>: View {
    let axis: Axis
    /// Size of the first pane along `axis`.
    @Binding var firstSize: Double
    let firstRange: ClosedRange<Double>
    let secondMinimum: Double
    @ViewBuilder let first: First
    @ViewBuilder let second: Second

    var body: some View {
        GeometryReader { geometry in
            let total = axis == .horizontal ? geometry.size.width : geometry.size.height
            let upper = max(firstRange.lowerBound, min(firstRange.upperBound, total - secondMinimum))
            let size = min(max(firstSize, firstRange.lowerBound), upper)
            let handle = ResizeHandle(axis: axis, size: $firstSize, range: firstRange.lowerBound...upper,
                                      growsTowardEnd: true)
            if axis == .horizontal {
                HStack(spacing: 0) {
                    first.frame(width: size).frame(maxHeight: .infinity)
                    handle
                    second.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    first.frame(height: size).frame(maxWidth: .infinity)
                    handle
                    second.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

/// A divider that can be dragged to resize the pane next to it.
struct ResizeHandle: View {
    let axis: Axis
    @Binding var size: Double
    let range: ClosedRange<Double>
    /// True when the pane being sized is before the divider (dragging right/down makes it bigger).
    let growsTowardEnd: Bool
    @State private var startSize: Double?

    var body: some View {
        Divider()
            .overlay {
                Color.clear
                    .frame(width: axis == .horizontal ? 8 : nil, height: axis == .vertical ? 8 : nil)
                    .contentShape(Rectangle())
                    .pointerStyle(.frameResize(position: axis == .horizontal ? .trailing : .bottom))
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let start = startSize ?? min(max(size, range.lowerBound), range.upperBound)
                                startSize = start
                                let delta = axis == .horizontal ? drag.translation.width : drag.translation.height
                                let proposed = growsTowardEnd ? start + delta : start - delta
                                size = min(max(proposed, range.lowerBound), range.upperBound)
                            }
                            .onEnded { _ in startSize = nil }
                    )
            }
            .accessibilityHidden(true)
    }
}
