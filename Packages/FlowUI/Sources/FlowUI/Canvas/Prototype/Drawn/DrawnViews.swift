// DrawnViews — the two UIKit views of the drawn renderer (ADR 0015 option B): a clipping container (the
// renderer's `view`) and the one drawn view whose layer holds every node and edge (PRD §11.11).

#if canImport(UIKit)
    import UIKit

    /// The renderer's `view`: `surfaceSunken`, clips the drawn view, reports layout.
    final class DrawnContainerView: UIView {
        var onLayout: (() -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    /// One opaque view whose backing layer is redrawn with Core Graphics: `contentsScale` is the screen
    /// scale (UIKit sets it), `contentMode = .redraw` is `needsDisplayOnBoundsChange`.
    final class DrawnCanvasView: UIView {
        var drawHandler: ((CGContext, CGRect) -> Void)?
        var onAppearanceChange: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = true
            contentMode = .redraw
            isUserInteractionEnabled = false
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DrawnCanvasView, _) in
                view.onAppearanceChange?()
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("DrawnCanvasView is created in code")
        }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            drawHandler?(ctx, rect)
        }
    }
#endif
