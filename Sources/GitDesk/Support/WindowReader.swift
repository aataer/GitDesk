import AppKit
import SwiftUI

/// The `NSWindow` a SwiftUI view lives in, for the few things SwiftUI can't do itself
/// (like growing the window to make room for a panel).
@MainActor
final class WindowReference {
    weak var window: NSWindow?
}

/// Put in a `.background` to fill a `WindowReference`.
struct WindowReader: NSViewRepresentable {
    let reference: WindowReference

    func makeNSView(context: Context) -> NSView { ReaderView(reference: reference) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        let reference: WindowReference

        init(reference: WindowReference) {
            self.reference = reference
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reference.window = window
        }
    }
}

extension NSWindow {
    /// Widens the window to at least `width`, staying on its screen (Xcode does this when an
    /// inspector opens). Returns false when the screen is too narrow for that.
    @discardableResult
    func growToFit(width: CGFloat) -> Bool {
        guard frame.width < width, !styleMask.contains(.fullScreen) else { return true }
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return false }
        var newFrame = frame
        newFrame.size.width = min(width, visible.width)
        // Grow to the right; slide left only as far as needed to stay on screen.
        if newFrame.maxX > visible.maxX { newFrame.origin.x = max(visible.minX, visible.maxX - newFrame.width) }
        if newFrame != frame { setFrame(newFrame, display: true, animate: true) }
        return newFrame.width >= width
    }
}
